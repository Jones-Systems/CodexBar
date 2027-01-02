import Foundation
import Testing
@testable import CodexBarCore

struct ClaudeCLISessionTests {
    @Test
    func `Claude session reuse requires explicit request and account scoped ownership`() {
        #expect(!ClaudeStatusProbe.shouldKeepCLISessionAlive(requested: false))
        #expect(ClaudeStatusProbe.shouldKeepCLISessionAlive(requested: true))
    }

    @Test
    func `Claude session scope changes with account and config root and fails closed without identity`() throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-scope-\(UUID().uuidString)", isDirectory: true)
        let firstRoot = root.appendingPathComponent("first", isDirectory: true)
        let secondRoot = root.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: firstRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let firstEnvironment = ["CLAUDE_CONFIG_DIR": firstRoot.path]
        let secondEnvironment = ["CLAUDE_CONFIG_DIR": secondRoot.path]
        let configURL = firstRoot.appendingPathComponent(".config.json")
        try Data(#"{"oauthAccount":{"accountUuid":"account-a"}}"#.utf8).write(to: configURL)
        let accountA = ClaudeAccountProfile.sessionScope(environment: firstEnvironment)
        let accountARepeat = ClaudeAccountProfile.sessionScope(environment: firstEnvironment)

        try Data(#"{"oauthAccount":{"accountUuid":"account-b"}}"#.utf8).write(to: configURL)
        let accountB = ClaudeAccountProfile.sessionScope(environment: firstEnvironment)
        try Data(#"{"oauthAccount":{"accountUuid":"account-b"}}"#.utf8)
            .write(to: secondRoot.appendingPathComponent(".config.json"))
        let accountBInSecondRoot = ClaudeAccountProfile.sessionScope(environment: secondEnvironment)
        let secureRoot = root.appendingPathComponent("secure", isDirectory: true)
        let accountBInDifferentSecureRoot = ClaudeAccountProfile.sessionScope(environment: [
            "CLAUDE_CONFIG_DIR": firstRoot.path,
            "CLAUDE_SECURESTORAGE_CONFIG_DIR": secureRoot.path,
        ])
        try FileManager.default.removeItem(at: configURL)
        let firstFallbackID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let secondFallbackID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let missingFirst = ClaudeAccountProfile.sessionScope(
            environment: firstEnvironment,
            fallbackID: firstFallbackID)
        let missingSecond = ClaudeAccountProfile.sessionScope(
            environment: firstEnvironment,
            fallbackID: secondFallbackID)

        #expect(accountA == accountARepeat)
        #expect(accountA != accountB)
        #expect(accountB != accountBInSecondRoot)
        #expect(accountB != accountBInDifferentSecureRoot)
        #expect(missingFirst != missingSecond)
    }

    @Test(arguments: [0.0, 0.12])
    func `profile environment launches and identifies the reusable session`(responseDelay: TimeInterval) async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-environment-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let logURL = directory.appendingPathComponent("launches.log")
        let cliURL = try Self.makeEnvironmentEchoingClaudeCLI(
            in: directory,
            logURL: logURL,
            responseDelay: responseDelay)
        let session = ClaudeCLISession()
        let firstConfig = directory.appendingPathComponent("profile-a", isDirectory: true)
        let firstSecureStorage = directory.appendingPathComponent("secure-a", isDirectory: true)
        let firstHome = directory.appendingPathComponent("home-a", isDirectory: true)
        let secondConfig = directory.appendingPathComponent("profile-b", isDirectory: true)
        let secondSecureStorage = directory.appendingPathComponent("secure-b", isDirectory: true)
        let secondHome = directory.appendingPathComponent("home-b", isDirectory: true)
        let firstStaleTranscript = try Self.makeStaleProbeTranscript(in: firstConfig)
        let secondStaleTranscript = try Self.makeStaleProbeTranscript(in: secondConfig)

        var firstEnvironment = ProcessInfo.processInfo.environment
        firstEnvironment["CODEXBAR_DISABLE_CLAUDE_WATCHDOG"] = "1"
        firstEnvironment["CLAUDE_CONFIG_DIR"] = firstConfig.path
        firstEnvironment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = firstSecureStorage.path
        firstEnvironment["HOME"] = firstHome.path

        var secondEnvironment = firstEnvironment
        secondEnvironment["CLAUDE_CONFIG_DIR"] = secondConfig.path
        secondEnvironment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = secondSecureStorage.path
        secondEnvironment["HOME"] = secondHome.path

        try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
            do {
                let first = try await Self.captureProfileStatus(
                    session: session,
                    binary: cliURL.path,
                    timeout: 2,
                    environment: firstEnvironment)
                let second = try await Self.captureProfileStatus(
                    session: session,
                    binary: cliURL.path,
                    timeout: 2,
                    environment: secondEnvironment)
                let reused = try await Self.captureProfileStatus(
                    session: session,
                    binary: cliURL.path,
                    timeout: 2,
                    environment: secondEnvironment)
                await session.reset()

                #expect(first.contains("Account: \(firstConfig.path)"))
                #expect(second.contains("Account: \(secondConfig.path)"))
                #expect(reused.contains("Account: \(secondConfig.path)"))
            } catch {
                await session.reset()
                throw error
            }
        }

        let launches = try String(contentsOf: logURL, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        #expect(launches == [
            "start:\(firstConfig.path):\(firstSecureStorage.path):\(firstHome.path)",
            "start:\(secondConfig.path):\(secondSecureStorage.path):\(secondHome.path)",
        ])
        #expect(!FileManager.default.fileExists(atPath: firstStaleTranscript.path))
        #expect(!FileManager.default.fileExists(atPath: secondStaleTranscript.path))
    }

    @Test
    func `overlapping profile captures serialize PTY ownership`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-overlap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let logURL = directory.appendingPathComponent("launches.log")
        let cliURL = try Self.makeEnvironmentEchoingClaudeCLI(in: directory, logURL: logURL)
        let session = ClaudeCLISession()
        let firstConfig = directory.appendingPathComponent("profile-a", isDirectory: true)
        let secondConfig = directory.appendingPathComponent("profile-b", isDirectory: true)

        var firstEnvironment = ProcessInfo.processInfo.environment
        firstEnvironment["CODEXBAR_DISABLE_CLAUDE_WATCHDOG"] = "1"
        firstEnvironment["CLAUDE_CONFIG_DIR"] = firstConfig.path
        var secondEnvironment = firstEnvironment
        secondEnvironment["CLAUDE_CONFIG_DIR"] = secondConfig.path
        let capturedFirstEnvironment = firstEnvironment
        let capturedSecondEnvironment = secondEnvironment

        try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
            let firstTask = Task {
                try await Self.captureProfileStatus(
                    session: session,
                    binary: cliURL.path,
                    timeout: 5,
                    environment: capturedFirstEnvironment)
            }
            do {
                try await Self.waitForLaunchCount(1, at: logURL)
            } catch {
                firstTask.cancel()
                _ = await firstTask.result
                await session.reset()
                throw error
            }

            let secondTask = Task {
                try await Self.captureProfileStatus(
                    session: session,
                    binary: cliURL.path,
                    timeout: 5,
                    environment: capturedSecondEnvironment)
            }

            do {
                let first = try await firstTask.value
                let second = try await secondTask.value
                await session.reset()

                #expect(first.contains("Account: \(firstConfig.path)"))
                #expect(!first.contains("Account: \(secondConfig.path)"))
                #expect(second.contains("Account: \(secondConfig.path)"))
            } catch {
                firstTask.cancel()
                secondTask.cancel()
                _ = await firstTask.result
                _ = await secondTask.result
                await session.reset()
                throw error
            }
        }

        let launches = try String(contentsOf: logURL, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        #expect(launches.map { $0.split(separator: ":")[1] } == [
            Substring(firstConfig.path),
            Substring(secondConfig.path),
        ])
    }

    #if canImport(Darwin)
    /// Jones regression: the watchdog-isolated launch keeps per-profile `CLAUDE_CONFIG_DIR` identity, Jones #67
    /// MCP isolation and the probe-local settings. Uses a fake `claude` script and the locally compiled watchdog.
    @Test
    func `watchdog launch keeps the profile environment and probe isolation arguments`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-watchdog-args-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let watchdogURL = try await ClaudeWatchdogTests.buildWatchdogExecutable(in: directory)
        let argumentsURL = directory.appendingPathComponent("arguments.txt")
        let configDirectory = directory.appendingPathComponent("profile-a", isDirectory: true)
        let cliURL = directory.appendingPathComponent("claude")
        try """
        #!/bin/sh
        printf '%s\\n' "$@" > '\(argumentsURL.path)'
        while IFS= read -r line; do
          case "$line" in
            *"/status"*)
              printf 'Account: %s parent=%s\\n__STATUS_DONE__\\n' "$CLAUDE_CONFIG_DIR" "$PPID"
              ;;
            *"/exit"*)
              exit 0
              ;;
          esac
        done
        """.write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)

        let environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": directory.appendingPathComponent("home", isDirectory: true).path,
            "CLAUDE_CONFIG_DIR": configDirectory.path,
            "CODEXBAR_HELPER_CODEXBARCLAUDEWATCHDOG": watchdogURL.path,
        ]
        let session = ClaudeCLISession()
        let output: String
        do {
            output = try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
                try await session.capture(
                    subcommand: "/status",
                    binary: cliURL.path,
                    timeout: 8,
                    environment: environment,
                    idleTimeout: nil,
                    stopOnSubstrings: ["__STATUS_DONE__"],
                    settleAfterStop: 0)
            }
        } catch {
            await session.reset()
            throw error
        }
        let line = try #require(output.components(separatedBy: "\n").first { $0.contains("Account: ") })
        let parentText = try #require(line.components(separatedBy: "parent=").last)
        let parentPID = try #require(pid_t(parentText.trimmingCharacters(in: .whitespacesAndNewlines)))
        let parentPath = DarwinProcessEnumerator.executablePath(pid: parentPID)
        await session.reset()

        #expect(line.contains("Account: \(configDirectory.path) "))
        #expect(parentPath == watchdogURL.resolvingSymlinksInPath().path)
        var arguments = try String(contentsOf: argumentsURL, encoding: .utf8)
            .components(separatedBy: "\n")
        #expect(arguments.last?.isEmpty == true)
        arguments.removeLast()
        #expect(Array(arguments.dropLast()) == [
            "--allowed-tools",
            "",
            "--mcp-config",
            #"{"mcpServers":{}}"#,
            "--strict-mcp-config",
            "--settings",
            #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#,
            "--session-id",
        ])
        #expect(UUID(uuidString: arguments.last ?? "") != nil)
    }
    #endif

    @Test
    func `probe launch reuses one persisted session identifier`() throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-session-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = ClaudeCLISession.loadOrCreateProbeSessionID(in: directory)
        let second = ClaudeCLISession.loadOrCreateProbeSessionID(in: directory)

        #expect(first == second)
        #expect(ClaudeCLISession.launchArguments(sessionID: first) == [
            "--allowed-tools",
            "",
            "--mcp-config",
            #"{"mcpServers":{}}"#,
            "--strict-mcp-config",
            "--settings",
            #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#,
            "--session-id",
            first.uuidString.lowercased(),
        ])

        let file = directory.appendingPathComponent(".codexbar-session-id")
        let persisted = try String(contentsOf: file, encoding: .utf8)
        #expect(persisted == first.uuidString.lowercased())
        #if os(macOS) || os(Linux)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o600)
        #endif
    }

    @Test
    func `invalid persisted probe session identifier is replaced`() throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let file = directory.appendingPathComponent(".codexbar-session-id")
        try "invalid".write(to: file, atomically: true, encoding: .utf8)

        let sessionID = ClaudeCLISession.loadOrCreateProbeSessionID(in: directory)
        let persisted = try String(contentsOf: file, encoding: .utf8)

        #expect(persisted == sessionID.uuidString.lowercased())
    }

    @Test
    func `unwritable probe directory keeps one process local fallback identifier`() {
        let directory = URL(fileURLWithPath: "/dev/null/CodexBar-ClaudeProbe", isDirectory: true)

        let first = ClaudeCLISession.loadOrCreateProbeSessionID(in: directory)
        let second = ClaudeCLISession.loadOrCreateProbeSessionID(in: directory)

        #expect(first == second)
    }

    @Test
    func `reset lets Claude finish saving after a large exit redraw`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-exit-save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let events = directory.appendingPathComponent("events.log")
        // The redraw is larger than a PTY buffer, so the save is only reached while something reads the terminal.
        let (session, _) = try await Self.startExitFixture(in: directory, onExit: """
        /bin/dd if=/dev/zero bs=1024 count=128 2>/dev/null
        /bin/sleep 0.35
        echo saved >> '\(events.path)'
        exit 0
        """)

        await session.reset()

        #expect((try? String(contentsOf: events, encoding: .utf8)) == "saved\n")
    }

    @Test
    func `reset stops a Claude that never exits without blocking the app`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-exit-stuck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (session, pid) = try await Self.startExitFixture(in: directory, onExit: ":")

        let started = ContinuousClock.now
        let reset = Task {
            await session.reset()
            return ContinuousClock.now
        }
        try await Task.sleep(for: .milliseconds(80))
        #expect(kill(pid, 0) == 0)
        await MainActor.run {}
        await session.respondForTesting()
        let responded = ContinuousClock.now
        let finished = await reset.value

        #expect(responded < finished)
        #expect(finished - started >= .seconds(TTYCommandRunner.exitGrace))
        #expect(finished - started < .seconds(15))
        #expect(await Self.waitForExit(of: pid))
    }

    @Test
    func `quitting stops a Claude that is still in its exit grace period`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-claude-exit-quit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let events = directory.appendingPathComponent("events.log")

        try await TTYCommandRunner.withIsolatedActiveProcessRegistryForAsyncTesting {
            let (session, pid) = try await Self.startExitFixture(in: directory, onExit: "echo exit >> '\(events.path)'")
            let reset = Task { await session.reset() }
            try await Self.waitForLaunchCount(1, at: events)
            #expect(TTYCommandRunner.hasActiveProcesses)

            let quit = ContinuousClock.now
            TTYCommandRunner.terminateActiveProcessesForAppShutdown()
            #expect(await Self.waitForExit(of: pid))
            #expect(ContinuousClock.now - quit < .seconds(TTYCommandRunner.exitGrace - 1))
            await reset.value
        }
    }

    private static func waitForExit(of pid: pid_t) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while kill(pid, 0) == 0 {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Starts a fake `claude` that answers `/status` with its PID and runs `onExit` when it reads `/exit`.
    private static func startExitFixture(
        in directory: URL,
        onExit: String) async throws -> (session: ClaudeCLISession, pid: pid_t)
    {
        let cliURL = directory.appendingPathComponent("claude")
        try """
        #!/bin/sh
        trap '' TERM HUP
        while IFS= read -r line; do
          case "$line" in
            *"/status"*) printf 'Probe ready: %s.\\n__STATUS_DONE__\\n' "$$" ;;
            *"/exit"*)
              \(onExit)
              ;;
          esac
        done
        while :; do /bin/sleep 1; done
        """.write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)
        let session = ClaudeCLISession()
        do {
            let output = try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
                try await session.capture(
                    subcommand: "/status",
                    binary: cliURL.path,
                    timeout: 8,
                    environment: [
                        "PATH": "/usr/bin:/bin",
                        "HOME": directory.path,
                        "CLAUDE_CONFIG_DIR": directory.path,
                        "CODEXBAR_DISABLE_CLAUDE_WATCHDOG": "1",
                    ],
                    idleTimeout: nil,
                    stopOnSubstrings: ["__STATUS_DONE__"],
                    settleAfterStop: 0)
            }
            let suffix = try #require(output.components(separatedBy: "Probe ready: ").last)
            let digits = String(suffix.prefix(while: \.isNumber))
            let pid = try #require(pid_t(digits))
            return (session, pid)
        } catch {
            await session.reset()
            throw error
        }
    }

    private static func captureProfileStatus(
        session: ClaudeCLISession,
        binary: String,
        timeout: TimeInterval,
        environment: [String: String]) async throws -> String
    {
        let configDirectory = try #require(environment["CLAUDE_CONFIG_DIR"])
        // PTY echo is not the fixture response; these tests check profile ownership, not idle latency.
        return try await session.capture(
            subcommand: "/status",
            binary: binary,
            timeout: timeout,
            environment: environment,
            idleTimeout: nil,
            stopOnSubstrings: ["Account: \(configDirectory)"],
            settleAfterStop: 0)
    }

    private static func makeEnvironmentEchoingClaudeCLI(
        in directory: URL,
        logURL: URL,
        responseDelay: TimeInterval = 0) throws -> URL
    {
        let url = directory.appendingPathComponent("claude")
        // Delay the response, not startup, so PTY echo arrives before the old 0.1-second idle window expires.
        let delayCommand = responseDelay > 0 ? "/bin/sleep \(responseDelay)" : ""
        let script = """
        #!/bin/sh
        printf 'start:%s:%s:%s\n' \
          "$CLAUDE_CONFIG_DIR" \
          "$CLAUDE_SECURESTORAGE_CONFIG_DIR" \
          "$HOME" >> '\(logURL.path)'
        while IFS= read -r line; do
          case "$line" in
            *"/status"*)
              \(delayCommand)
              printf 'Account: %s\n' "$CLAUDE_CONFIG_DIR"
              ;;
            *"/exit"*)
              exit 0
              ;;
          esac
        done
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private static func makeStaleProbeTranscript(in configDirectory: URL) throws -> URL {
        let projectDirectory = configDirectory
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(
                ClaudeProbeSessionArtifactCleaner.claudeProjectDirectoryName(
                    for: ClaudeStatusProbe.probeWorkingDirectoryURL()),
                isDirectory: true)
        try FileManager.default.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        let transcript = projectDirectory.appendingPathComponent("stale.jsonl")
        try Data("{}\n".utf8).write(to: transcript)
        return transcript
    }

    private static func waitForLaunchCount(_ expectedCount: Int, at logURL: URL) async throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            let count = (try? String(contentsOf: logURL, encoding: .utf8))?
                .split(separator: "\n")
                .count ?? 0
            if count >= expectedCount {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw ClaudeCLISession.SessionError.timedOut
    }
}

extension ClaudeCLISession {
    /// Returns only when the actor is free to run other work.
    fileprivate func respondForTesting() {}
}
