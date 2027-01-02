import Foundation
import Testing
@testable import CodexBarCore

struct ClaudeDirectUsageFallbackTests {
    private final class InvocationLog: @unchecked Sendable {
        private let url: URL
        private let lock = NSLock()

        init(url: URL) {
            self.url = url
        }

        func contents() -> String {
            self.lock.withLock {
                (try? String(contentsOf: self.url, encoding: .utf8)) ?? ""
            }
        }
    }

    @Test
    func `passive claude probes always disable the cli auto updater`() {
        let environment = ClaudeCLISession.launchEnvironment(baseEnv: [
            "DISABLE_AUTOUPDATER": "0",
            ClaudeOAuthCredentialsStore.environmentTokenKey: "oauth-token",
            "ANTHROPIC_API_KEY": "api-token",
        ])

        #expect(environment["DISABLE_AUTOUPDATER"] == "1")
        #expect(environment[ClaudeOAuthCredentialsStore.environmentTokenKey] == nil)
        #expect(environment["ANTHROPIC_API_KEY"] == nil)
    }

    @Test
    func `claude probes use the classic renderer without changing the selected profile`() {
        let environment = ClaudeCLISession.launchEnvironment(baseEnv: [
            "CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN": "0",
            "CLAUDE_CODE_NO_FLICKER": "1",
            "CLAUDE_CONFIG_DIR": "/synthetic/claude-profile",
            "CLAUDE_CLI_PATH": "/synthetic/bin/claude-wrapper",
        ])

        #expect(environment["CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN"] == "1")
        #expect(environment["CLAUDE_CONFIG_DIR"] == "/synthetic/claude-profile")
        #expect(environment["CLAUDE_CLI_PATH"] == "/synthetic/bin/claude-wrapper")
        #expect(ClaudeCLISession.launchArguments(sessionID: UUID()).contains("--strict-mcp-config"))
    }

    @Test(arguments: [false, true])
    func `cli source falls back to direct usage when pty usage fails to load`(returnsQuota: Bool) async throws {
        let cliLogURL = TestFixtureScratch.root
            .appendingPathComponent("claude-direct-fallback-log-\(UUID().uuidString).txt")
        let log = InvocationLog(url: cliLogURL)
        let fakeCLI = try Self.makeDirectFallbackClaudeCLI(logURL: cliLogURL, returnsQuota: returnsQuota)
        let fetcher = ClaudeUsageFetcher(
            browserDetection: BrowserDetection(cacheTTL: 0),
            environment: [
                "CLAUDE_CLI_PATH": fakeCLI.path,
                ClaudeOAuthCredentialsStore.environmentTokenKey: "oauth-token",
                ClaudeOAuthCredentialsStore.environmentScopesKey: "user:profile",
                "ANTHROPIC_ADMIN_KEY": "admin-token",
            ],
            dataSource: .cli)

        try await ClaudeCLISession.withIsolatedSessionForTesting {
            try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
                try await ClaudeStatusProbe.withCaptureTimingOverridesForTesting(usageSettleAfterStop: 0) {
                    try await ClaudeCLIResolver.withResolvedBinaryPathOverrideForTesting(fakeCLI.path) {
                        do {
                            let snapshot = try await fetcher.loadLatestUsage(model: "sonnet")
                            #expect(returnsQuota, "Subscription-only usage should fail parsing")
                            #expect(snapshot.primary.usedPercent == 15)
                            #expect(snapshot.secondary == nil)
                            #expect(snapshot.opus == nil)
                            #expect(snapshot.extraRateWindows.map(\.title) == ["Fable only"])
                            #expect(snapshot.extraRateWindows.first?.window.usedPercent == 32)
                            #expect(snapshot.accountEmail == nil)
                        } catch let ClaudeUsageError.parseFailed(message) {
                            #expect(!returnsQuota)
                            #expect(message.lowercased().contains("subscription"))
                        } catch let ClaudeStatusProbeError.parseFailed(message) {
                            #expect(!returnsQuota)
                            #expect(message.lowercased().contains("subscription"))
                        }
                    }
                }
            }
        }

        let invocations = log.contents()
        #expect(invocations.contains("pty-usage"))
        #expect(invocations.contains("direct-usage"))
        #expect(invocations.contains("pty-auto-updater-disabled"))
        #expect(invocations.contains("direct-auto-updater-disabled"))
        #expect(!invocations.contains("pty-status"))
        #expect(!invocations.contains("pty-secret-env"))
        #expect(!invocations.contains("direct-secret-env"))
        #expect(!invocations.contains("remote-registration-would-occur"))
        #expect(!invocations.contains("user-hook-would-run"))

        let lines = invocations.split(separator: "\n").map(String.init)
        let isolation = #"--mcp-config {"mcpServers":{}} --strict-mcp-config"#
        let settings = try "--settings \(#require(ClaudeCLISession.probeSettingsArguments.last))"
        #expect(lines.contains("direct-args:\(isolation) \(settings) /usage"))
        let ptyArgs = lines.filter { $0.hasPrefix("pty-args:") }
        #expect(!ptyArgs.isEmpty)
        #expect(ptyArgs.allSatisfy { $0.contains(" \(isolation) \(settings) --session-id ") })
    }

    @Test
    func `direct usage fallback keeps the probe's strict empty mcp configuration`() throws {
        #expect(ClaudeCLISession.mcpIsolationArguments == [
            "--mcp-config",
            #"{"mcpServers":{}}"#,
            "--strict-mcp-config",
        ])
        #expect(ClaudeUsageFetcher.directUsageArguments == [
            "--mcp-config",
            #"{"mcpServers":{}}"#,
            "--strict-mcp-config",
            "--settings",
            #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#,
            "/usage",
        ])

        // `--mcp-config` is variadic, so a boolean flag must end it before any appended operand or option.
        let isolation = ClaudeCLISession.mcpIsolationArguments
        #expect(isolation.last == "--strict-mcp-config")
        let configIndex = try #require(isolation.firstIndex(of: "--mcp-config"))
        let config = try #require(isolation[configIndex + 1].data(using: .utf8))
        let decoded = try #require(JSONSerialization.jsonObject(with: config) as? [String: Any])
        let servers = try #require(decoded["mcpServers"] as? [String: Any])
        #expect(decoded.count == 1)
        #expect(servers.isEmpty)

        // Probe settings follow the terminated MCP isolation and stay process-local.
        let settings = ClaudeCLISession.probeSettingsArguments
        #expect(settings.first == "--settings")
        #expect(settings.count == 2)
        let settingsData = try #require(settings.last?.data(using: .utf8))
        let decodedSettings = try #require(JSONSerialization.jsonObject(with: settingsData) as? [String: Bool])
        #expect(decodedSettings == ["remoteControlAtStartup": false, "disableAllHooks": true])
    }

    @Test
    func `direct usage timeout keeps original pty failure`() async throws {
        let cliLogURL = TestFixtureScratch.root
            .appendingPathComponent("claude-direct-timeout-log-\(UUID().uuidString).txt")
        let log = InvocationLog(url: cliLogURL)
        let fakeCLI = try Self.makeDirectTimeoutClaudeCLI(logURL: cliLogURL)
        let fetcher = ClaudeUsageFetcher(
            browserDetection: BrowserDetection(cacheTTL: 0),
            environment: ["CLAUDE_CLI_PATH": fakeCLI.path],
            dataSource: .cli)

        await ClaudeCLISession.withIsolatedSessionForTesting {
            await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
                await ClaudeStatusProbe.withCaptureTimingOverridesForTesting(usageSettleAfterStop: 0) {
                    await ClaudeUsageFetcher.withDirectCLIUsageTimeoutOverrideForTesting(0.05) {
                        await ClaudeCLIResolver.withResolvedBinaryPathOverrideForTesting(fakeCLI.path) {
                            do {
                                _ = try await fetcher.loadLatestUsage(model: "sonnet")
                                #expect(Bool(false), "PTY failure should still surface")
                            } catch let ClaudeStatusProbeError.parseFailed(message) {
                                #expect(message.lowercased().contains("could not load usage data"))
                            } catch {
                                #expect(Bool(false), "Unexpected error: \(error)")
                            }
                        }
                    }
                }
            }
        }

        let invocations = log.contents()
        #expect(invocations.contains("pty-usage"))
        #expect(invocations.contains("direct-usage"))
        #expect(invocations.contains("direct-saved"))
    }

    private static func makeDirectFallbackClaudeCLI(logURL: URL, returnsQuota: Bool) throws -> URL {
        let transcript = returnsQuota
            ? """
            Settings Status Config Usage
            Loading usage data…
            SettingsStatusConfigUsage
            Current session
            15% used
            Currentweek(Fable)
            68% remaining
            """
            : "You are currently using your subscription to power your Claude Code usage"
        return try self.makeClaudeCLI(name: "claude-direct-fallback", logURL: logURL, scriptBody: """
        last=''
        for last; do :; done
        MODE=pty
        if [ "$last" = "/usage" ]; then MODE=direct; fi
        REMOTE_CONTROL_DISABLED=0
        USER_HOOKS_DISABLED=0
        EXPECT_SETTINGS=0
        for argument in "$@"; do
          if [ "$EXPECT_SETTINGS" = "1" ]; then
            case "$argument" in *'"remoteControlAtStartup":false'*) REMOTE_CONTROL_DISABLED=1 ;; esac
            case "$argument" in *'"disableAllHooks":true'*) USER_HOOKS_DISABLED=1 ;; esac
          fi
          EXPECT_SETTINGS=0
          if [ "$argument" = "--settings" ]; then EXPECT_SETTINGS=1; fi
        done
        if [ "$REMOTE_CONTROL_DISABLED" != "1" ]; then
          printf '%s-remote-registration-would-occur\\n' "$MODE" >> "$LOG_FILE"
        fi
        if [ "$USER_HOOKS_DISABLED" != "1" ]; then
          printf '%s-user-hook-would-run\\n' "$MODE" >> "$LOG_FILE"
        fi
        if [ "$last" = "/usage" ]; then
          printf 'direct-usage\\n' >> "$LOG_FILE"
          printf 'direct-args:%s\\n' "$*" >> "$LOG_FILE"
          if [ "$DISABLE_AUTOUPDATER" = "1" ]; then
            printf 'direct-auto-updater-disabled\\n' >> "$LOG_FILE"
          fi
          if [ -n "$CODEXBAR_CLAUDE_OAUTH_TOKEN" ] ||
             [ -n "$CODEXBAR_CLAUDE_OAUTH_SCOPES" ] ||
             [ -n "$ANTHROPIC_ADMIN_KEY" ]; then
            printf 'direct-secret-env\\n' >> "$LOG_FILE"
          fi
          printf '%s\\n' '\(transcript)'
          exit 0
        fi
        printf 'pty-args:%s\\n' "$*" >> "$LOG_FILE"
        while IFS= read -r line; do
          case "$line" in
            *"/usage"*)
              printf 'pty-usage\\n' >> "$LOG_FILE"
              if [ "$DISABLE_AUTOUPDATER" = "1" ]; then
                printf 'pty-auto-updater-disabled\\n' >> "$LOG_FILE"
              fi
              if [ -n "$CODEXBAR_CLAUDE_OAUTH_TOKEN" ] ||
                 [ -n "$CODEXBAR_CLAUDE_OAUTH_SCOPES" ] ||
                 [ -n "$ANTHROPIC_ADMIN_KEY" ]; then
                printf 'pty-secret-env\\n' >> "$LOG_FILE"
              fi
              printf '%s\\n' 'Failed to load usage data'
              ;;
            *"/status"*)
              printf 'pty-status\\n' >> "$LOG_FILE"
              printf '%s\\n' 'Account: subscription@example.com'
              ;;
            *"/exit"*)
              exit 0
              ;;
          esac
        done
        """)
    }

    private static func makeDirectTimeoutClaudeCLI(logURL: URL) throws -> URL {
        try self.makeClaudeCLI(name: "claude-direct-timeout", logURL: logURL, scriptBody: """
        last=''
        for last; do :; done
        if [ "$last" = "/usage" ]; then
          printf 'direct-usage\\n' >> "$LOG_FILE"
          /bin/sleep 0.12
          printf 'direct-saved\\n' >> "$LOG_FILE"
          exec /bin/sleep 30
        fi
        while IFS= read -r line; do
          case "$line" in
            *"/usage"*)
              printf 'pty-usage\\n' >> "$LOG_FILE"
              printf '%s\\n' 'Failed to load usage data'
              ;;
            *"/exit"*)
              exit 0
              ;;
          esac
        done
        """)
    }

    private static func makeClaudeCLI(name: String, logURL: URL, scriptBody: String) throws -> URL {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scriptURL = directory.appendingPathComponent("claude")
        let script = """
        #!/bin/sh
        LOG_FILE='\(logURL.path)'
        \(scriptBody)
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o755))],
            ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}
