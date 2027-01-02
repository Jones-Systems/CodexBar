import Foundation
import Testing
@testable import CodexBarCore

struct ClaudeCLIAuthStatusProbeTests {
    @Test
    func `parses logged in status`() {
        #expect(ClaudeCLIAuthStatusProbe.parseLoggedIn(#"{"loggedIn":true,"authMethod":"claude.ai"}"#))
    }

    @Test
    func `rejects logged out and malformed status`() {
        #expect(!ClaudeCLIAuthStatusProbe.parseLoggedIn(#"{"loggedIn":false,"authMethod":"none"}"#))
        #expect(!ClaudeCLIAuthStatusProbe.parseLoggedIn("not-json"))
        #expect(!ClaudeCLIAuthStatusProbe.parseLoggedIn(#"{"authMethod":"none"}"#))
        #expect(ClaudeCLIAuthStatusProbe.parseStatus(#"{"loggedIn":false}"#) == .loggedOut)
        #expect(ClaudeCLIAuthStatusProbe.parseStatus("not-json") == nil)
    }

    @Test
    func `auth status uses the Claude owner working directory for relative profiles`() async throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("ClaudeCLIAuthStatusProbe-\(UUID().uuidString)", isDirectory: true)
        let workingDirectory = root.appendingPathComponent("probe", isDirectory: true)
        let profile = workingDirectory.appendingPathComponent("relative-profile", isDirectory: true)
        let invocationLog = root.appendingPathComponent("invocation.log")
        let binary = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: profile.appendingPathComponent(".config.json"))
        defer { try? FileManager.default.removeItem(at: root) }

        let script = """
        #!/bin/sh
        if [ -f "$CLAUDE_CONFIG_DIR/.config.json" ]; then
          FOUND=yes
        else
          FOUND=no
        fi
        printf '%s|%s\n' "$PWD" "$FOUND" > '\(invocationLog.path)'
        printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai"}'
        """
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let loggedIn = await ClaudeCLIAuthStatusProbe.isLoggedIn(
            binary: binary.path,
            environment: [ClaudeConfigPaths.configDirectoryEnvironmentKey: "relative-profile"],
            workingDirectory: workingDirectory)

        #expect(loggedIn)
        #expect(try String(contentsOf: invocationLog, encoding: .utf8) == "\(workingDirectory.path)|yes\n")
    }

    @Test
    func `nonzero logged out status remains definitive`() async throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("ClaudeCLIAuthStatusProbe-\(UUID().uuidString)", isDirectory: true)
        let binary = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("#!/bin/sh\nprintf '%s\\n' '{\"loggedIn\":false}'\nexit 1\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let status = await ClaudeCLIAuthStatusProbe.authenticationStatus(
            binary: binary.path,
            environment: [:],
            workingDirectory: root)

        #expect(status == .loggedOut)
    }

    @Test
    func `auth checks never overlap`() async throws {
        let (binary, events) = try Self.makeFakeClaude("""
        echo start >> events
        /bin/sleep 0.06
        echo saved >> events
        echo '{"loggedIn":true}'
        """)
        let root = binary.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }

        async let first = ClaudeCLIAuthStatusProbe.authenticationStatus(
            binary: binary.path, environment: [:], workingDirectory: root, timeout: 20)
        async let second = ClaudeCLIAuthStatusProbe.authenticationStatus(
            binary: binary.path, environment: [:], workingDirectory: root, timeout: 20)

        let statuses = await [first, second]
        #expect(statuses == [.loggedIn, .loggedIn])
        #expect((try? String(contentsOf: events, encoding: .utf8)) == "start\nsaved\nstart\nsaved\n")
    }

    @Test
    func `a one-shot command that never exits is stopped at a fixed limit`() async throws {
        let (binary, events) = try Self.makeFakeClaude("""
        trap '' TERM
        echo $$ > events
        while :; do /bin/sleep 1; done
        """)
        let root = binary.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }

        let started = ContinuousClock.now
        await #expect(throws: SubprocessRunnerError.self) { try await Self.runOneShot(binary, timeout: 0.1) }

        #expect(ContinuousClock.now - started >= .seconds(TTYCommandRunner.exitGrace))
        #expect(ContinuousClock.now - started < .seconds(15))
        let pid = try await Self.waitForPID(in: events)
        #expect(kill(pid, 0) != 0)
    }

    @Test
    func `a one-shot command can finish saving after its timeout`() async throws {
        let (binary, events) = try Self.makeFakeClaude("""
        /bin/sleep 0.15
        echo saved > events
        echo answer
        """)
        let root = binary.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try await Self.runOneShot(binary, timeout: 0.05)

        #expect(result.stdout == "answer\n")
        #expect((try? String(contentsOf: events, encoding: .utf8)) == "saved\n")
    }

    @Test
    func `cancelling a one-shot command returns early and lets the child save`() async throws {
        let (binary, events) = try Self.makeFakeClaude("""
        echo $$ > events
        while [ ! -f release ]; do /bin/sleep 0.005; done
        echo saved >> events
        """)
        let root = binary.deletingLastPathComponent()
        let release = root.appendingPathComponent("release")
        defer {
            try? Data().write(to: release)
            try? FileManager.default.removeItem(at: root)
        }

        let (exited, exit) = AsyncStream.makeStream(of: Void.self)
        let command = Task { try await Self.runOneShot(binary, onExit: { exit.finish() }) }
        _ = try await Self.waitForPID(in: events)
        command.cancel()
        await #expect(throws: CancellationError.self) { try await command.value }
        #expect(try !String(contentsOf: events, encoding: .utf8).contains("saved"))
        try Data().write(to: release)

        for await _ in exited {}
        #expect(try String(contentsOf: events, encoding: .utf8).hasSuffix("saved\n"))
    }

    @Test
    func `quitting stops a running one-shot command`() async throws {
        let (binary, events) = try Self.makeFakeClaude("""
        trap '' TERM
        echo $$ > events
        while :; do /bin/sleep 1; done
        """)
        let root = binary.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }

        try await TTYCommandRunner.withIsolatedActiveProcessRegistryForAsyncTesting {
            let command = Task { try await Self.runOneShot(binary) }
            let pid = try await Self.waitForPID(in: events)

            let quit = ContinuousClock.now
            TTYCommandRunner.terminateActiveProcessesForAppShutdown()
            _ = await command.result

            #expect(ContinuousClock.now - quit < .seconds(5))
            #expect(kill(pid, 0) != 0)
            await #expect(throws: SubprocessRunnerError.self) { try await Self.runOneShot(binary) }
        }
    }

    private static func runOneShot(
        _ binary: URL,
        timeout: TimeInterval = 10,
        onExit: @escaping @Sendable () async -> Void = {}) async throws -> SubprocessResult
    {
        let command = ClaudeOneShotCommand(
            binary: binary.path,
            arguments: [],
            environment: ["PATH": "/usr/bin:/bin"],
            currentDirectoryURL: binary.deletingLastPathComponent(),
            label: "test")
        return try await command.run(timeout: timeout, onExit: onExit)
    }

    private static func waitForPID(in events: URL) async throws -> pid_t {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if let line = try? String(contentsOf: events, encoding: .utf8), line.hasSuffix("\n"),
               let pid = pid_t(line.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                return pid
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw CocoaError(.fileReadNoSuchFile)
    }

    /// Creates a fake `claude` in its own directory; `events` is relative to that working directory.
    private static func makeFakeClaude(_ body: String) throws -> (binary: URL, events: URL) {
        let root = TestFixtureScratch.root
            .appendingPathComponent("ClaudeCLIAuthStatusProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let binary = root.appendingPathComponent("claude")
        try "#!/bin/sh\n\(body)\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return (binary, root.appendingPathComponent("events"))
    }
}
