import Foundation
import Testing
@testable import CodexBarCLI
@testable import CodexBarCore

struct TestLiveAccessTests {
    /// A name that no computer can have, so even without the refusal nothing answers.
    private static let website = "https://person:secret@live-access.invalid/usage?token=secret"

    // MARK: - Websites

    @Test
    func `the shared web client refuses a real website and names the request`() async throws {
        let request = try Self.expectedRequest(Self.website)

        let error = await #expect(throws: URLError.self) { try await ProviderHTTPClient.shared.data(for: request) }

        #expect(error?.code == .notConnectedToInternet)
        #expect(error?.localizedDescription.contains("GET https://live-access.invalid/usage.") == true)
        #expect(error?.localizedDescription.contains("secret") == false)
    }

    @Test
    func `a web client with its own session refuses a real website too`() async throws {
        let request = try Self.expectedRequest(Self.website, method: "POST")

        let error = await #expect(throws: URLError.self) { try await ProviderHTTPClient().data(for: request) }

        #expect(error?.localizedDescription.contains("POST https://live-access.invalid/usage.") == true)
    }

    @Test
    func `a made-up answer comes before the refusal`() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MadeUpAnswer.self] + (configuration.protocolClasses ?? [])
        let client = ProviderHTTPClient(session: ProviderHTTPClient.redirectGuardedSession(
            configuration: configuration))

        let (data, _) = try await client.data(for: Self.expectedRequest(Self.website))

        #expect(String(bytes: data, encoding: .utf8) == "made up")
    }

    @Test
    func `both web clients still reach a server on this computer`() async throws {
        try await CLIServeRawHTTPTests.withServer(
            handler: { _ in CLILocalHTTPResponse(status: .ok, body: Data("local".utf8), extraHeaders: []) },
            body: { port in
                let request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/usage")))
                for client in [ProviderHTTPClient.shared, ProviderHTTPClient()] {
                    let (data, _) = try await client.data(for: request)
                    #expect(String(bytes: data, encoding: .utf8) == "local")
                }
            })
    }

    @Test(arguments: [
        ("https://chatgpt.com/backend-api/wham/usage", true),
        ("http://10.0.0.5:8080/usage", true),
        ("wss://localhost.example.com/", true),
        ("https://127.example.com/", true),
        ("http://localhost:8080/usage", false),
        ("http://127.0.0.1:49152/usage", false),
        ("http://[::1]:49152/usage", false),
        ("file:///usage.json", false),
        ("data:text/plain,usage", false),
    ])
    func `only other computers count as real websites`(address: String, isReal: Bool) {
        #expect(TestLiveAccess.isRealWebsite(URL(string: address)) == isReal)
    }

    /// A web view asks through another process, so its page is replaced before the request leaves.
    @Test
    func `a web view gets an empty page instead of a real website`() throws {
        let real = try TestLiveAccess.page(Self.expectedRequest(Self.website))
        #expect(real.url?.absoluteString == "about:blank")

        let local = try URLRequest(url: #require(URL(string: "http://127.0.0.1:8080/usage")))
        #expect(TestLiveAccess.page(local) == local)
    }

    // MARK: - Installed tools

    /// The empty search path keeps this test from starting a real Codex when the refusal is missing.
    @Test
    func `starting an installed tool fails and names it`() async {
        let error = await #expect(throws: SubprocessRunnerError.self) {
            try await SubprocessRunner.run(
                binary: "/usr/bin/env",
                arguments: ["codex", TestLiveAccess.expectedRefusal],
                environment: ["PATH": "/var/empty"],
                timeout: 5,
                label: "installed tool")
        }

        #expect(error?.localizedDescription.contains("A test tried to start an installed tool: codex.") == true)
    }

    private static let programs: [(path: String, arguments: [String], refused: String?)] = [
        ("/opt/homebrew/bin/codex", [], "/opt/homebrew/bin/codex"),
        ("/Users/person/.local/bin/claude", ["--version"], "/Users/person/.local/bin/claude"),
        ("/opt/homebrew/bin/node", ["tool.js"], "/opt/homebrew/bin/node"),
        ("claude", [], "claude"),
        ("/usr/bin/env", ["codex", "app-server"], "codex"),
        ("/usr/bin/env", ["-i", "HOME=/tmp", "/opt/homebrew/bin/claude"], "/opt/homebrew/bin/claude"),
        ("/Helpers/CodexBarClaudeWatchdog", ["--", "/opt/homebrew/bin/claude"], "/opt/homebrew/bin/claude"),
        ("/usr/bin/env", ["git", "status"], nil),
        ("/bin/sh", ["-c", "exit 0"], nil),
        ("/usr/bin/git", ["status"], nil),
    ]

    @Test
    func `system programs may start and installed ones may not`() {
        for program in Self.programs {
            let refused = TestLiveAccess.installedTool(program.path, arguments: program.arguments)
            #expect(refused == program.refused, "\(program.path) \(program.arguments)")
        }
    }

    @Test
    func `a fake tool in the test folder may start and a link to an installed one may not`() throws {
        let folder = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = folder.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: fake)
        let link = folder.appendingPathComponent("claude")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/usr/bin/true")

        #expect(TestLiveAccess.installedTool(fake.path) == nil)
        #expect(TestLiveAccess.installedTool(link.path) == link.path)
        #expect(!TestLiveAccess.skipsShell(fake.path))
        #expect(TestLiveAccess.skipsShell("/bin/zsh"))
    }

    // MARK: - Settings

    #if os(macOS)
    @Test(arguments: ["com.steipete.codexbar", "com.steipete.codexbar.debug", "com.jonessystems.codexbar"])
    func `settings of an installed app are looked up in the test folder`(domain: String) {
        let folder = TestFixtureScratch.root.path
        #expect(TestLiveAccess.settingsDomain(domain) == "\(folder)/\(domain)")
        #expect(TestLiveAccess.settingsDomain("a-test-suite") == "a-test-suite")
    }

    @Test
    func `the command-line tool does not read the settings of an installed app`() throws {
        let key = "live-access-\(UUID().uuidString)"
        let folder = TestFixtureScratch.root.path
        let settings = try #require(ScratchUserDefaults(suiteName: "\(folder)/com.steipete.codexbar"))
        settings.set("from the test folder", forKey: key)
        defer { settings.removeObject(forKey: key) }

        #expect(CodexBarCLI.stringFromAppDefaults(key) == "from the test folder")
    }
    #endif

    // MARK: - When it is on

    @Test
    func `it is off in the app and in a live test someone asked for`() {
        let isolated = ["CODEXBAR_TEST_SESSION_FILE_ISOLATION": "1"]
        #expect(TestLiveAccess.isBlocked)
        #expect(TestLiveAccess.isBlocked(isTestProcess: true, environment: [:]))
        #expect(TestLiveAccess.isBlocked(isTestProcess: false, environment: isolated))
        #expect(!TestLiveAccess.isBlocked(isTestProcess: false, environment: ["PATH": "/usr/bin"]))
        for key in ["LIVE_TEST", "LIVE_CODEX_TTY", "LIVE_CLAUDE_TTY"] {
            #expect(!TestLiveAccess.isBlocked(isTestProcess: true, environment: isolated.merging([key: "1"]) { $1 }))
        }
    }

    // MARK: - New code

    /// Fails when new code asks the web or starts a program without going through the refusal.
    @Test
    func `new live calls go through the refusal`() throws {
        let matches = try Self.sourceFiles(matching: [
            ["URLSession.shared", "URLSession(", "URLSession.init(", "webView.load("],
            [" Process()", "(Process()", "posix_spawn(", "posix_spawnp("],
        ])
        let webCalls = matches[0]
        #expect(webCalls == [
            // `CostUsageFetcher.defaultModelsDevClient` keeps tests away from it. A change in this file would make
            // every person's app read all its session files again.
            "ModelsDevPricing.swift",
        ], "Use ProviderHTTPClient, TestLiveAccess.sharedSession or TestLiveAccess.page")

        let launches = matches[1]
        #expect(launches == [
            "ClaudeOAuthCredentials+SecurityCLIReader.swift", // /usr/bin/security, which KeychainTestSafety decides on
            "ClaudeUsageFetcher.swift", // /usr/bin/which
            "CostUsageScanner.swift", // git
            "MainThreadHangWatchdog.swift", // /usr/bin/sample
            "TTYCommandRunner.swift", // /usr/bin/which. It starts tools through SpawnedProcessGroup.
            "main.swift", // CodexBarClaudeWatchdog. Its caller checks the tool.
        ], "Call TestLiveAccess.checkTool right before the program starts")
    }

    /// The class registered last answers first, so a stub registered before the refusal would never be asked.
    @Test
    func `stubs for the shared session are registered after the refusal`() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let registerNeedle = Data("URLProtocol.registerClass(".utf8)
        let offenders = try Self.swiftFiles(below: tests).filter { file in
            let data = try Data(contentsOf: file)
            guard data.range(of: registerNeedle) != nil else { return false }
            let source = try #require(String(data: data, encoding: .utf8))
            return source.contains("URLProtocol.registerClass(") && !source.contains("_ = TestLiveAccess.sharedSession")
        }
        #expect(offenders.map(\.lastPathComponent) == [], "Call `_ = TestLiveAccess.sharedSession` first")
    }

    // MARK: - Helpers

    private static func expectedRequest(_ address: String, method: String = "GET") throws -> URLRequest {
        let request = try NSMutableURLRequest(url: #require(URL(string: address)))
        request.httpMethod = method
        URLProtocol.setProperty(true, forKey: TestLiveAccess.expectedRefusal, in: request)
        return request as URLRequest
    }

    private static func swiftFiles(below folder: URL) throws -> [URL] {
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        return files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// Source files with a line of code that has one of the calls and no line that uses the refusal.
    private static func sourceFiles(matching callGroups: [[String]]) throws -> [[String]] {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)
        let refusalNeedle = Data("TestLiveAccess".utf8)
        let groupNeedles = callGroups.map { calls in calls.map { Data($0.utf8) } }
        var matchedFiles = Array(repeating: [String](), count: callGroups.count)
        for file in try Self.swiftFiles(below: sources) {
            let data = try Data(contentsOf: file)
            var candidateGroups: [Int] = []
            for (groupIndex, needles) in groupNeedles.enumerated()
                where needles.contains(where: { data.range(of: $0) != nil })
            {
                candidateGroups.append(groupIndex)
            }
            guard !candidateGroups.isEmpty, data.range(of: refusalNeedle) == nil else { continue }
            let source = try #require(String(data: data, encoding: .utf8))
            guard !source.contains("TestLiveAccess") else { continue }
            let lines = source.split(separator: "\n")
            let filename = file.lastPathComponent
            for groupIndex in candidateGroups {
                let calls = callGroups[groupIndex]
                let hasUncommentedCall = lines.contains { line in
                    !line.drop(while: \.isWhitespace).hasPrefix("//") && calls.contains { line.contains($0) }
                }
                if hasUncommentedCall {
                    matchedFiles[groupIndex].append(filename)
                }
            }
        }
        return matchedFiles.map { $0.sorted() }
    }

    private final class MadeUpAnswer: URLProtocol, @unchecked Sendable {
        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            guard let url = self.request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data("made up".utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }
}
