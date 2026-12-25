import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Keeps tests on this computer: no real website, and no installed Codex, Claude or other tool.
///
/// An attempt fails with an error that names it. It is also written to a file in the test folder, and the test
/// runner fails the run when that file has a line. The shipped app never turns this on.
package enum TestLiveAccess {
    /// Read by `Scripts/ci_swift_test_by_suite.py`.
    package static let refusalLogName = "refused-live-access.log"
    /// The tests of the refusals set this on a request or pass it to a program, so that they do not fail the run.
    static let expectedRefusal = "CodexBarExpectedRefusal"

    /// On in test processes and in the command-line tools they start, except in a live test someone asked for.
    package static let isBlocked = Self.isBlocked(
        isTestProcess: TestProcessSafety.isRunningUnderTests(),
        environment: ProcessInfo.processInfo.environment)

    static func isBlocked(isTestProcess: Bool, environment: [String: String]) -> Bool {
        guard isTestProcess || environment["CODEXBAR_TEST_SESSION_FILE_ISOLATION"] == "1" else { return false }
        return !["LIVE_TEST", "LIVE_CODEX_TTY", "LIVE_CLAUDE_TTY"].contains { environment[$0] == "1" }
    }

    // MARK: - Websites

    /// `URLSession.shared`, which refuses real websites in tests. Stubs registered after this call answer first.
    package static var sharedSession: URLSession {
        guard self.isBlocked else { return .shared }
        #if os(Linux)
        return self.offlineSession
        #else
        _ = self.sharedSessionGuard
        return .shared
        #endif
    }

    #if os(Linux)
    /// Linux gives `URLSession.shared` its protocols once, so a class registered later may never be asked.
    private static let offlineSession = URLSession(configuration: Self.offline(.ephemeral))
    #else
    private static let sharedSessionGuard = URLProtocol.registerClass(RefusingURLProtocol.self)
    #endif

    /// Adds the refusal after a test's own stubs and before the system's web protocols.
    package static func offline(_ configuration: URLSessionConfiguration) -> URLSessionConfiguration {
        guard self.isBlocked else { return configuration }
        let system = (URLSessionConfiguration.ephemeral.protocolClasses ?? []).map { ObjectIdentifier($0) }
        var classes = configuration.protocolClasses ?? []
        let index = classes.firstIndex { system.contains(ObjectIdentifier($0)) } ?? classes.endIndex
        classes.insert(RefusingURLProtocol.self, at: index)
        configuration.protocolClasses = classes
        return configuration
    }

    static func isRealWebsite(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https", "ws", "wss"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty
        else { return false }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        let isLoopback = numbers.count == 4 && numbers.first == 127 && !numbers.contains(nil)
        return !(isLoopback || host == "localhost" || host.hasSuffix(".localhost") || ["::1", "[::1]"].contains(host))
    }

    /// Names the request without its query, which can hold a token.
    static func websiteRefusal(for request: URLRequest) -> URLError {
        var parts = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        parts?.query = nil
        parts?.fragment = nil
        parts?.user = nil
        parts?.password = nil
        let asked = "\(request.httpMethod ?? "GET") \(parts?.string ?? "unknown address")"
        let message = "A test asked a real website: \(asked). Give the test a made-up answer."
        // Not a code that callers retry, so a refused test fails at once.
        return URLError(.notConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// A web view loads pages in another process, where the refusal cannot answer. A test gets an empty page.
    package static func page(_ request: URLRequest) -> URLRequest {
        guard self.isBlocked, self.isRealWebsite(request.url), let empty = URL(string: "about:blank") else {
            return request
        }
        if URLProtocol.property(forKey: self.expectedRefusal, in: request) == nil {
            self.record(self.websiteRefusal(for: request).localizedDescription)
        }
        return URLRequest(url: empty)
    }

    final class RefusingURLProtocol: URLProtocol, @unchecked Sendable {
        override static func canInit(with request: URLRequest) -> Bool {
            TestLiveAccess.isRealWebsite(request.url)
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            let refusal = TestLiveAccess.websiteRefusal(for: self.request)
            if URLProtocol.property(forKey: TestLiveAccess.expectedRefusal, in: self.request) == nil {
                TestLiveAccess.record(refusal.localizedDescription)
            }
            self.client?.urlProtocol(self, didFailWithError: refusal)
        }

        override func stopLoading() {}
    }

    // MARK: - Installed tools

    package struct ToolRefusal: LocalizedError {
        let path: String

        package var errorDescription: String? {
            "A test tried to start an installed tool: \(self.path). Point the test at a fake one."
        }
    }

    /// Call right before starting a program that a test could have found on this computer.
    package static func checkTool(_ path: String, arguments: [String] = []) throws {
        guard self.isBlocked, let tool = self.installedTool(path, arguments: arguments) else { return }
        let refusal = ToolRefusal(path: tool)
        if !arguments.contains(self.expectedRefusal) { self.record(refusal.localizedDescription) }
        throw refusal
    }

    /// Starts the program, which itself starts the tool, unless the tool must be refused.
    package static func run(_ process: Process, tool: String) throws {
        try self.checkTool(tool)
        try process.run()
    }

    /// The program to refuse, or nil for a system program or a file inside the test folders.
    static func installedTool(
        _ path: String,
        arguments: [String] = [],
        environment: [String: String] = ProcessInfo.processInfo.environment) -> String?
    {
        // `/usr/bin/env tool …` and `watchdog -- tool …` start the tool they name.
        let name = URL(fileURLWithPath: path).lastPathComponent
        if name == "env" || name == "CodexBarClaudeWatchdog",
           let tool = arguments.first(where: { !$0.hasPrefix("-") && !$0.contains("=") }), tool != path
        {
            return self.installedTool(tool, environment: environment)
        }
        // Provider-specific by design: These are the tools that hold a login on this computer.
        let agents: Set = ["codex", "claude", "agy", "cswap"]
        guard path.hasPrefix("/") else { return agents.contains(path) ? path : nil }
        if self.isInTestFolder(path, environment: environment) { return nil }
        let system: Set = ["/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/libexec"]
        let folder = URL(fileURLWithPath: path).resolvingSymlinksInPath().deletingLastPathComponent().path
        return system.contains(folder) && !agents.contains(name) ? nil : path
    }

    /// The person's own shell runs their startup files, so tests go without it, as if it had found nothing.
    package static func skipsShell(_ path: String) -> Bool {
        self.isBlocked && !self.isInTestFolder(path)
    }

    private static func isInTestFolder(
        _ path: String,
        environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool
    {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().pathComponents
        return [
            environment[TestFixtureScratch.workspaceEnvironmentKey],
            environment[TestFixtureScratch.parentEnvironmentKey],
            FileManager.default.temporaryDirectory.path,
        ].compactMap(\.self).contains {
            resolved.starts(with: URL(fileURLWithPath: $0).resolvingSymlinksInPath().pathComponents)
        }
    }

    // MARK: - Settings

    /// Where to look for the installed app's settings. Tests and the tools they start use the test folder.
    package static func settingsDomain(
        _ domain: String,
        environment: [String: String] = ProcessInfo.processInfo.environment) -> String
    {
        #if os(macOS)
        let installed: Set = ["com.steipete.codexbar", "com.steipete.codexbar.debug", "com.jonessystems.codexbar"]
        guard self.isBlocked, installed.contains(domain),
              let folder = environment[TestFixtureScratch.parentEnvironmentKey]
        else { return domain }
        return URL(fileURLWithPath: folder).appendingPathComponent(domain).path
        #else
        return domain
        #endif
    }

    // MARK: - Record

    private static let recordLock = NSLock()

    private static func record(_ message: String) {
        self.recordLock.lock()
        defer { self.recordLock.unlock() }
        // Next to the test's own output, which shows which test it was. A tool's output belongs to its caller.
        if TestProcessSafety.isRunningUnderTests() {
            print("Refused: \(message)")
        }
        guard let folder = ProcessInfo.processInfo.environment[TestFixtureScratch.parentEnvironmentKey] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent(self.refusalLogName)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((message + "\n").utf8))
    }
}
