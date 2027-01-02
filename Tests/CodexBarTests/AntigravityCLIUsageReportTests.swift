#if canImport(Darwin)
import Darwin
#endif
import Foundation
import Testing
@testable import CodexBarCore

/// Adapted from upstream `AntigravityCLIUsageReportTests` (steipete/CodexBar #4451, #4963, #4077, #5463)
/// for Jones's version-gated, profile-scoped `AntigravityQuota` route. Every case uses a fake `agy` script.
@Suite(.serialized)
struct AntigravityCLIUsageReportTests {
    private static let quota = """
    {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[
        {"name":"Gemini Models","buckets":[
            {"id":"weekly","name":"Weekly","window":"weekly","remaining_fraction":0.5},
            {"id":"session","name":"Session","window":"5h","remaining_fraction":0.75}
        ]}
    ]}}}
    """

    struct Fixture {
        let directory: URL
        let binary: URL

        var environment: [String: String] {
            ["ANTIGRAVITY_CLI_PATH": self.binary.path, "FIXTURE_DIR": self.directory.path, "PATH": "/usr/bin:/bin"]
        }

        func file(_ name: String) -> URL {
            self.directory.appendingPathComponent(name)
        }

        func invocations() -> [String] {
            ((try? String(contentsOf: self.file("invocations"), encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }

        var versionCalls: Int {
            self.invocations().count { $0 == "--version" }
        }

        func setVersion(_ version: String) throws {
            try version.write(to: self.file("version"), atomically: true, encoding: .utf8)
        }

        func text(_ name: String) -> String? {
            (try? String(contentsOf: self.file(name), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func script(usage: String) -> String {
        """
        #!/bin/sh
        [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] || exit 1
        printf '%s\\n' "$*" >> "$FIXTURE_DIR/invocations"
        case "$*" in
          --version)
            if [ -f "$FIXTURE_DIR/block-version" ]; then : > "$FIXTURE_DIR/started"; exec sleep 30; fi
            cat "$FIXTURE_DIR/version" ;;
          'usage --json'|'\u{2D}p /usage --output-format json')
        \(usage)
            ;;
          *) exit 2 ;;
        esac
        """
    }

    private static func makeFixture(
        version: String = "1.5.22",
        usage: String = #"cat "$FIXTURE_DIR/quota""#) throws -> Fixture
    {
        let directory = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixture = Fixture(directory: directory, binary: directory.appendingPathComponent("agy"))
        try Self.writeExecutable(Self.script(usage: usage), to: fixture.binary)
        try fixture.setVersion(version)
        try Self.quota.write(to: fixture.file("quota"), atomically: true, encoding: .utf8)
        return fixture
    }

    private static func writeExecutable(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    /// Starts a 30-second background sleeper in the CLI's process group and records its PID.
    /// The sleeper outlives the CLI unless cleanup terminates it.
    private static func sleeper(_ name: String) -> String {
        #"sleep 30 >/dev/null 2>&1 & echo $! > "$FIXTURE_DIR/\#(name).pid""#
    }

    /// `pwd` reports macOS's physical `/private/var` spelling; the removed directory cannot be resolved.
    private static func canonical(_ path: String) -> String {
        path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    // MARK: - Version cache

    @Test
    func `unchanged agy executable reuses its version across refreshes and rechecks replacements`() async throws {
        let fixture = try Self.makeFixture(version: "1.5.21")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let cache = AntigravityVersionCache()
        for _ in 0..<3 {
            let snapshot = try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
            #expect(snapshot.primary?.usedPercent == 25)
        }
        #expect(fixture.versionCalls == 1)
        #expect(fixture.invocations().filter { $0 != "--version" }.allSatisfy { $0.hasPrefix("-p /usage") })

        // A changed modification time is a changed executable.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: fixture.binary.path)
        _ = try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
        #expect(fixture.versionCalls == 2)

        // Same-path replacement with an identical size and modification time still has a new inode.
        let replacement = try Data(contentsOf: fixture.binary)
        try replacement.write(to: fixture.binary, options: .atomic)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1000), .posixPermissions: 0o700],
            ofItemAtPath: fixture.binary.path)
        try fixture.setVersion("1.5.22")
        _ = try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
        #expect(fixture.versionCalls == 3)
        #expect(fixture.invocations().last == "usage --json")
    }

    @Test
    func `unknown versions are not cached and keep the update guidance`() async throws {
        let fixture = try Self.makeFixture(version: "not found")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let cache = AntigravityVersionCache()
        for _ in 0..<2 {
            await #expect(throws: AntigravityQuotaError.updateCLI) {
                try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
            }
        }
        #expect(fixture.invocations() == ["--version", "--version"])
    }

    @Test
    func `profiles with different executables keep their own cached versions`() async throws {
        let personal = try Self.makeFixture(version: "1.5.22")
        let work = try Self.makeFixture(version: "1.5.21")
        defer {
            try? FileManager.default.removeItem(at: personal.directory)
            try? FileManager.default.removeItem(at: work.directory)
        }
        let cache = AntigravityVersionCache()
        for _ in 0..<2 {
            _ = try await AntigravityQuota.fetch(environment: personal.environment, versionCache: cache)
            _ = try await AntigravityQuota.fetch(environment: work.environment, versionCache: cache)
        }
        #expect(personal.invocations() == ["--version", "usage --json", "usage --json"])
        #expect(work.invocations() == ["--version", "-p /usage --output-format json", "-p /usage --output-format json"])
    }

    @Test
    func `direct command failure is not retried through the legacy route when the version is current`() async throws {
        let fixture = try Self.makeFixture(version: "1.5.22", usage: "exit 1")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let cache = AntigravityVersionCache()
        for _ in 0..<2 {
            await #expect(throws: AntigravityQuotaError.commandFailed) {
                try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
            }
        }
        #expect(fixture.invocations() == ["--version", "usage --json", "usage --json"])
    }

    // MARK: - Passive runner

    @Test
    func `quota command runs in a removed private directory with profile environment intact`() async throws {
        let fixture = try Self.makeFixture(usage: """
        pwd > "$FIXTURE_DIR/pwd"
        command -v open > "$FIXTURE_DIR/open-path"
        printf '%s' "$BROWSER" > "$FIXTURE_DIR/browser"
        printf '%s' "$GEMINI_HOME" > "$FIXTURE_DIR/gemini-home"
        printf '%s %s' "$$" "$(ps -o pgid= -p $$ | tr -d ' ')" > "$FIXTURE_DIR/group"
        [ -t 0 ] || : > "$FIXTURE_DIR/stdin-not-tty"
        cat "$FIXTURE_DIR/quota"
        """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        var environment = fixture.environment
        environment["GEMINI_HOME"] = "/fixture/profiles/work/.gemini"
        _ = try await AntigravityQuota.fetch(environment: environment, versionCache: AntigravityVersionCache())

        let workingDirectory = try #require(fixture.text("pwd"))
        #expect(workingDirectory != "/")
        #expect(URL(fileURLWithPath: workingDirectory).lastPathComponent.hasPrefix("codexbar-agy-"))
        #expect(!FileManager.default.fileExists(atPath: workingDirectory))
        let launcher = Self.canonical(workingDirectory + "/open")
        #expect(fixture.text("open-path").map(Self.canonical) == launcher)
        #expect(fixture.text("browser").map(Self.canonical) == launcher)
        #expect(fixture.text("gemini-home") == "/fixture/profiles/work/.gemini")
        // The trampoline execs agy in place, so the CLI leads the process group that cleanup targets.
        let group = try #require(fixture.text("group")).split(separator: " ")
        #expect(group.count == 2 && group[0] == group[1])
        #expect(FileManager.default.fileExists(atPath: fixture.file("stdin-not-tty").path))
    }

    @Test
    func `signed-out refresh cannot launch the system browser and reports sign-in`() async throws {
        // agy's OAuth launcher resolves `open`/`xdg-open` through PATH and honors BROWSER.
        // The fixture's own launchers only write a marker, so a failing guard cannot open a browser.
        let fixture = try Self.makeFixture(usage: """
        for name in open xdg-open; do
          launcher=$(command -v "$name")
          case "$launcher" in
            */codexbar-agy-*/"$name") ;;
            *) exit 30 ;;
          esac
          "$launcher" https://example.invalid/oauth || true
        done
        command -v open > "$FIXTURE_DIR/open-path"
        "$BROWSER" https://example.invalid/oauth || true
        echo "Authentication required. Please visit the URL to log in:" >&2
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        for name in ["open", "xdg-open", "browser"] {
            try Self.writeExecutable(
                "#!/bin/sh\necho invoked >> \"$FIXTURE_DIR/browser-invoked\"\nexit 1\n",
                to: fixture.file(name))
        }
        var environment = fixture.environment
        environment["PATH"] = fixture.directory.path + ":/usr/bin:/bin"
        environment["BROWSER"] = fixture.file("browser").path

        await #expect(throws: AntigravityQuotaError.signedOut) {
            try await AntigravityQuota.fetch(environment: environment, versionCache: AntigravityVersionCache())
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.file("browser-invoked").path))
        let openPath = try #require(fixture.text("open-path"))
        #expect(!FileManager.default.fileExists(atPath: openPath))
    }

    @Test
    func `a login prompt on a successful exit is reported as signed out`() async throws {
        let fixture = try Self.makeFixture(usage: #"echo "Select login method:""#)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await #expect(throws: AntigravityQuotaError.signedOut) {
            try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: AntigravityVersionCache())
        }
    }

    @Test
    func `malformed quota output stays distinct from sign-in`() async throws {
        let fixture = try Self.makeFixture(usage: #"echo '{"status":"SUCCESS"'"#)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await #expect(throws: AntigravityQuotaError.invalidOutput) {
            try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: AntigravityVersionCache())
        }
    }

    @Test
    func `successful refresh reaps descendants left in the CLI process group`() async throws {
        let fixture = try Self.makeFixture(usage: """
        \(Self.sleeper("grouped"))
        \(Self.sleeper("second"))
        cat "$FIXTURE_DIR/quota"
        """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let snapshot = try await AntigravityQuota.fetch(
            environment: fixture.environment, versionCache: AntigravityVersionCache())
        #expect(snapshot.secondary?.usedPercent == 50)
        try await Self.expectGone(fixture, "grouped")
        try await Self.expectGone(fixture, "second")
    }

    @Test
    func `timeout terminates the CLI and its descendants`() async throws {
        let fixture = try Self.makeFixture(usage: """
        \(Self.sleeper("grouped"))
        exec sleep 30
        """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let cache = AntigravityVersionCache()
        let started = Date()
        #if DEBUG
        let timeouts = AsyncStream.makeStream(of: (@Sendable () -> Void).self)
        let scheduleTimeout: SubprocessRunner.TimeoutScheduler = { _, fire in
            timeouts.continuation.yield(fire)
        }
        let fetchTask = Task {
            defer { timeouts.continuation.finish() }
            return try await SubprocessRunner.$scheduleTimeoutForTesting.withValue(scheduleTimeout) {
                try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache, timeout: 10)
            }
        }
        defer { fetchTask.cancel() }
        var iterator = timeouts.stream.makeAsyncIterator()
        _ = try #require(await iterator.next())
        let fireUsageTimeout = try #require(await iterator.next())
        try await Self.waitForPID(fixture, "grouped")
        Thread.detachNewThread { fireUsageTimeout() }
        await #expect(throws: AntigravityQuotaError.timedOut) {
            try await fetchTask.value
        }
        #else
        await #expect(throws: AntigravityQuotaError.timedOut) {
            try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache, timeout: 1)
        }
        #endif
        #expect(Date().timeIntervalSince(started) < 10)
        try await Self.expectGone(fixture, "grouped")
    }

    @Test
    func `profile switch in flight cancels the CLI and the next profile refreshes cleanly`() async throws {
        let fixture = try Self.makeFixture(usage: """
        printf '%s\\n' "$GEMINI_HOME" >> "$FIXTURE_DIR/homes"
        if [ "$GEMINI_HOME" = /fixture/personal ]; then
          \(Self.sleeper("grouped"))
          : > "$FIXTURE_DIR/started"
          exec sleep 30
        fi
        cat "$FIXTURE_DIR/quota"
        """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let cache = AntigravityVersionCache()
        var personal = fixture.environment
        personal["GEMINI_HOME"] = "/fixture/personal"
        let inFlight = Task {
            try await AntigravityQuota.fetch(environment: personal, versionCache: cache)
        }
        try await Self.waitForFile(fixture.file("started"))
        // UsageStore invalidation cancels the in-flight refresh task when the selected profile changes.
        inFlight.cancel()
        await #expect(throws: CancellationError.self) { try await inFlight.value }
        try await Self.expectGone(fixture, "grouped")

        var work = fixture.environment
        work["GEMINI_HOME"] = "/fixture/work"
        let snapshot = try await AntigravityQuota.fetch(environment: work, versionCache: cache)
        #expect(snapshot.primary?.usedPercent == 25)
        #expect(fixture.text("homes") == "/fixture/personal\n/fixture/work")
        #expect(fixture.versionCalls == 1)
    }

    @Test
    func `cancelled version probe is not cached`() async throws {
        let fixture = try Self.makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try Data().write(to: fixture.file("block-version"))
        let cache = AntigravityVersionCache()
        let inFlight = Task {
            try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
        }
        try await Self.waitForFile(fixture.file("started"))
        inFlight.cancel()
        await #expect(throws: CancellationError.self) { try await inFlight.value }

        try FileManager.default.removeItem(at: fixture.file("block-version"))
        _ = try await AntigravityQuota.fetch(environment: fixture.environment, versionCache: cache)
        #expect(fixture.invocations() == ["--version", "--version", "usage --json"])
    }

    // MARK: - Ownership and classification

    @Test
    func `group cleanup never signals CodexBar's group or processes older than the launch`() async throws {
        // A group leader that predates the cleanup's launch time, like a reused group ID would.
        let older = Process()
        older.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        older.arguments = ["-e", "setpgrp(0, 0); sleep 30"]
        try older.run()
        defer { if older.isRunning { older.terminate() } }
        let deadline = Date().addingTimeInterval(5)
        while getpgid(older.processIdentifier) != older.processIdentifier, Date() < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try await Task.sleep(for: .milliseconds(1100))

        let cleanup = AntigravityProcessGroupCleanup()
        // A process in CodexBar's own group, started after the launch.
        let sibling = Process()
        sibling.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sibling.arguments = ["30"]
        try sibling.run()
        defer { if sibling.isRunning { sibling.terminate() } }

        #expect(cleanup.members(of: getpgrp()).isEmpty)
        #expect(cleanup.members(of: older.processIdentifier).isEmpty)
        await cleanup.reapOffCooperativePool(group: getpgrp())
        await cleanup.reapOffCooperativePool(group: older.processIdentifier)
        #expect(older.isRunning)
        #expect(sibling.isRunning)
    }

    @Test
    func `subprocess failures map to fixed sanitized diagnostics`() {
        let secret = "https://lh3.googleusercontent.com/a/profile-photo user@example.com"
        #expect(AntigravityQuotaError.classify(.timedOut("label")) == .timedOut)
        #expect(AntigravityQuotaError.classify(.binaryNotFound("/missing/agy")) == .missingCLI)
        #expect(AntigravityQuotaError.classify(.outputTooLarge("label")) == .invalidOutput)
        #expect(AntigravityQuotaError.classify(.launchFailed(secret)) == .commandFailed)
        #expect(AntigravityQuotaError.classify(.nonZeroExit(code: 1, stderr: secret)) == .commandFailed)
        for stderr in ["You are not logged into Antigravity", "Error: UNAUTHENTICATED", "Please sign in again"] {
            #expect(AntigravityQuotaError.classify(.nonZeroExit(code: 1, stderr: stderr)) == .signedOut)
        }
        let errors: [AntigravityQuotaError] = [
            .missingCLI, .updateCLI, .signedOut, .timedOut, .setupFailed, .commandFailed, .invalidOutput, .noQuota,
        ]
        let messages = errors.compactMap(\.errorDescription)
        #expect(Set(messages).count == errors.count)
        #expect(messages.allSatisfy { !$0.contains("example.com") })
    }

    // MARK: - Helpers

    private static func waitForFile(_ url: URL, timeout: TimeInterval = 10) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !FileManager.default.fileExists(atPath: url.path) {
            guard Date() < deadline else {
                Issue.record("Timed out waiting for \(url.lastPathComponent)")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private static func waitForPID(_ fixture: Fixture, _ name: String, timeout: TimeInterval = 10) async throws {
        let url = fixture.file("\(name).pid")
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let raw = try? String(contentsOf: url, encoding: .utf8),
               raw.hasSuffix("\n"),
               pid_t(raw.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
            {
                return
            }
            guard Date() < deadline else {
                Issue.record("Timed out waiting for \(name).pid")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Waits for a recorded sleeper to exit; on failure, terminates the fixture's own sleeper.
    private static func expectGone(
        _ fixture: Fixture,
        _ name: String,
        sourceLocation: SourceLocation = #_sourceLocation) async throws
    {
        try await self.waitForFile(fixture.file("\(name).pid"))
        let pid = try #require(fixture.text("\(name).pid").flatMap { pid_t($0) }, sourceLocation: sourceLocation)
        let deadline = Date().addingTimeInterval(5)
        while kill(pid, 0) == 0 {
            guard Date() < deadline else {
                Issue.record("Descendant \(name) (\(pid)) survived cleanup", sourceLocation: sourceLocation)
                if DarwinProcessEnumerator.commandLine(pid: pid)?.hasPrefix("sleep 30") == true {
                    kill(pid, SIGKILL)
                }
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}
