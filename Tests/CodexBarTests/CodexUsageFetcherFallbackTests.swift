import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct CodexUsageFetcherFallbackTests {
    @Test
    func `missing CLI binary reports install guidance instead of not running`() async throws {
        let fetcher = UsageFetcher(
            environment: [:],
            initializeTimeoutSeconds: 0.1,
            requestTimeoutSeconds: 0.1,
            codexExecutableResolver: { _, _ in nil })

        do {
            _ = try await fetcher.loadLatestCLIAccountSnapshot()
            Issue.record("Expected missing Codex CLI to throw")
        } catch CodexStatusProbeError.codexNotInstalled {
            let message = CodexStatusProbeError.codexNotInstalled.localizedDescription
            #expect(message.contains("Codex CLI missing"))
            #expect(!message.contains("Codex not running"))
        } catch {
            Issue.record("Expected CodexStatusProbeError.codexNotInstalled, got \(type(of: error)): \(error)")
        }
    }

    @Test
    func `CLI usage recovers from RPC decode mismatch body payload`() {
        let snapshot = UsageFetcher._recoverCodexRPCUsageFromErrorForTesting(
            Self.decodeMismatchBodyMessage)

        #expect(snapshot?.primary?.usedPercent == 4)
        #expect(snapshot?.primary?.windowMinutes == 300)
        #expect(snapshot?.secondary?.usedPercent == 19)
        #expect(snapshot?.secondary?.windowMinutes == 10080)
        #expect(snapshot?.accountEmail(for: UsageProvider.codex) == "prolite-test@example.com")
        #expect(snapshot?.loginMethod(for: UsageProvider.codex) == "prolite")
    }

    @Test
    func `CLI credits recover from RPC decode mismatch body payload`() {
        let credits = UsageFetcher._recoverCodexRPCCreditsFromErrorForTesting(Self.decodeMismatchBodyMessage)

        #expect(credits?.remaining == 0)
    }

    @Test
    func `CLI credits recover from RPC error body when usage windows are unusable`() async throws {
        let stubCLIPath = try self.makeDecodeMismatchStubCodexCLI(message: Self.creditsOnlyDecodeMismatchBodyMessage)
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)
        let credits = try await fetcher.loadLatestCredits()

        #expect(credits.remaining == 14.5)
        await #expect(throws: UsageError.noRateLimitsFound) {
            _ = try await fetcher.loadLatestUsage()
        }
    }

    @Test
    func `CLI usage does not partially recover malformed RPC body without session lane`() {
        let snapshot = UsageFetcher._recoverCodexRPCUsageFromErrorForTesting(
            Self.partialDecodeBodyMessage)

        #expect(snapshot == nil)
    }

    @Test
    func `CLI usage recovers from RPC body without TTY fallback`() async throws {
        let stubCLIPath = try self.makeDecodeMismatchStubCodexCLI(message: Self.decodeMismatchBodyMessage)
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)
        let snapshot = try await fetcher.loadLatestUsage()

        #expect(snapshot.primary?.usedPercent == 4)
        #expect(snapshot.primary?.windowMinutes == 300)
        #expect(snapshot.secondary?.usedPercent == 19)
        #expect(snapshot.secondary?.windowMinutes == 10080)
    }

    @Test
    func `CLI credits recover from RPC body without TTY fallback`() async throws {
        let stubCLIPath = try self.makeDecodeMismatchStubCodexCLI(message: Self.decodeMismatchBodyMessage)
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)
        let credits = try await fetcher.loadLatestCredits()

        #expect(credits.remaining == 0)
    }

    @Test
    func `CLI credits load from RPC response without usage windows`() async throws {
        let stubCLIPath = try self.makeCreditsOnlyStubCodexCLI()
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)
        let credits = try await fetcher.loadLatestCredits()

        #expect(credits.remaining == 21)
        await #expect(throws: UsageError.noRateLimitsFound) {
            _ = try await fetcher.loadLatestUsage()
        }
    }

    @Test
    func `CLI usage starts app server with current read-only noninteractive arguments`() async throws {
        let stubCLIPath = try self.makePlanOnlyStubCodexCLI()
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)
        let snapshot = try await fetcher.loadLatestUsage()

        #expect(snapshot.primary == nil)
        #expect(snapshot.secondary == nil)
        #expect(snapshot.accountEmail(for: .codex) == "stub@example.com")
        #expect(snapshot.loginMethod(for: .codex) == "pro")
        #expect(snapshot.rateLimitsUnavailable(for: .codex))
    }

    @Test
    func `CLI plan and credits response without usage windows keeps unavailable limits`() async throws {
        let stubCLIPath = try self.makePlanOnlyStubCodexCLI(includeCredits: true)
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)
        let snapshot = try await fetcher.loadLatestCLIAccountSnapshot()

        #expect(snapshot.usage?.primary == nil)
        #expect(snapshot.usage?.secondary == nil)
        #expect(snapshot.usage?.rateLimitsUnavailable(for: .codex) == true)
        #expect(snapshot.credits?.remaining == 21)
    }

    /// Upstream 43f757068: after a subscription change the account response can still report the
    /// previous plan, so the fresh rate-limit plan wins; a missing or blank one falls back.
    @Test(arguments: ["pro", "plus", "", "  ", nil] as [String?], [false, true])
    func `CLI fresh usage plan takes precedence over cached account plan`(
        usagePlan: String?,
        includeWindows: Bool) async throws
    {
        let stubCLIPath = try self.makePlanOnlyStubCodexCLI(
            usagePlan: usagePlan,
            accountPlan: "plus",
            includeWindows: includeWindows)
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let snapshot = try await self.makeStubUsageFetcher(stubCLIPath).loadLatestCLIAccountSnapshot()

        let expectedPlan = usagePlan == "pro" ? "pro" : "plus"
        #expect(snapshot.identity?.loginMethod == expectedPlan)
        #expect(snapshot.usage?.loginMethod(for: .codex) == expectedPlan)
        #expect(snapshot.usage?.accountEmail(for: .codex) == "stub@example.com")
        #expect(snapshot.usage?.primary?.usedPercent == (includeWindows ? 12 : nil))
        #expect(snapshot.usage?.rateLimitsUnavailable(for: .codex) == !includeWindows)
    }

    @Test
    func `CLI usage fails when RPC body recovery misses session lane`() async throws {
        let stubCLIPath = try self.makeDecodeMismatchStubCodexCLI(message: Self.partialDecodeBodyMessage)
        defer { try? FileManager.default.removeItem(atPath: stubCLIPath) }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath)

        do {
            _ = try await fetcher.loadLatestUsage()
            Issue.record("Expected RPC failure without PTY fallback")
        } catch {
            #expect(error.localizedDescription.contains("Codex connection failed"))
        }
    }

    @Test
    func `hung CLI RPC rate limits request times out within budget`() async throws {
        let stubCLIPath = try self.makeHungRateLimitsStubCodexCLI()
        let requestPath = stubCLIPath + ".requests"
        defer {
            try? FileManager.default.removeItem(atPath: stubCLIPath)
            try? FileManager.default.removeItem(atPath: requestPath)
        }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath, requestTimeoutSeconds: 0.1)

        let started = Date()
        do {
            _ = try await fetcher.loadLatestUsage()
            Issue.record("Expected hung Codex RPC usage request to time out")
        } catch let error as RPCWireError {
            guard case let .timeout(method) = error else {
                Issue.record("Expected RPC timeout, got \(error)")
                return
            }
            #expect(method == "account/rateLimits/read")
        } catch {
            Issue.record("Expected RPCWireError.timeout, got \(type(of: error)): \(error)")
        }

        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < 5.0, "Hung RPC request must fail fast, took \(elapsed)s")
        #expect(try String(contentsOfFile: requestPath, encoding: .utf8) == "account/rateLimits/read\n")
    }

    @Test
    func `repeated hung CLI RPC requests stay bounded`() async throws {
        let stubCLIPath = try self.makeHungRateLimitsStubCodexCLI()
        let requestPath = stubCLIPath + ".requests"
        defer {
            try? FileManager.default.removeItem(atPath: stubCLIPath)
            try? FileManager.default.removeItem(atPath: requestPath)
        }

        let fetcher = self.makeStubUsageFetcher(stubCLIPath, requestTimeoutSeconds: 0.1)

        for attempt in 1...2 {
            let started = Date()
            do {
                _ = try await fetcher.loadLatestCredits()
                Issue.record("Expected hung Codex RPC credits request \(attempt) to time out")
            } catch let error as RPCWireError {
                guard case let .timeout(method) = error else {
                    Issue.record("Expected RPC timeout on attempt \(attempt), got \(error)")
                    return
                }
                #expect(method == "account/rateLimits/read")
            } catch {
                Issue.record("Expected RPCWireError.timeout on attempt \(attempt), got \(type(of: error)): \(error)")
            }

            let elapsed = Date().timeIntervalSince(started)
            #expect(elapsed < 5.0, "Hung RPC request \(attempt) must fail fast, took \(elapsed)s")
            #expect(try String(contentsOfFile: requestPath, encoding: .utf8)
                == String(repeating: "account/rateLimits/read\n", count: attempt))
        }
    }

    @Test(arguments: ["account/rateLimits/read", "account\\/rateLimits\\/read"])
    func `hung fixture recognizes both JSON slash encodings`(method: String) async throws {
        let stubCLIPath = try self.makeHungRateLimitsStubCodexCLI()
        let requestPath = stubCLIPath + ".requests"
        defer {
            try? FileManager.default.removeItem(atPath: stubCLIPath)
            try? FileManager.default.removeItem(atPath: requestPath)
        }
        let stdin = RPCChildProcessInput()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: stubCLIPath)
        process.arguments = ["app-server"]
        process.environment = ["CODEXBAR_TEST_RPC_REQUEST_PATH": requestPath]
        process.standardInput = stdin.pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { RPCChildProcessTeardown.terminate(process: process, stdin: stdin) }
        try stdin.write(Data("{\"id\":2,\"method\":\"\(method)\"}\n".utf8))

        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while (try? String(contentsOfFile: requestPath, encoding: .utf8)) != "account/rateLimits/read\n",
              ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(try String(contentsOfFile: requestPath, encoding: .utf8) == "account/rateLimits/read\n")
        #expect(process.isRunning)
    }

    private static let decodeMismatchBodyMessage = """
    failed to fetch codex rate limits: Decode error for https://chatgpt.com/backend-api/wham/usage:
    unknown variant `prolite`, expected one of `guest`, `free`, `go`, `plus`, `pro`;
    content-type=application/json; body={
      "user_id": "user-TEST",
      "account_id": "account-TEST",
      "email": "prolite-test@example.com",
      "plan_type": "prolite",
      "rate_limit": {
        "allowed": true,
        "limit_reached": false,
        "primary_window": {
          "used_percent": 4,
          "limit_window_seconds": 18000,
          "reset_after_seconds": 8657,
          "reset_at": 1776216359
        },
        "secondary_window": {
          "used_percent": 19,
          "limit_window_seconds": 604800,
          "reset_after_seconds": 187681,
          "reset_at": 1776395384
        }
      },
      "credits": {
        "has_credits": false,
        "unlimited": false,
        "overage_limit_reached": false,
        "balance": "0E-10"
      }
    }
    """

    private static let partialDecodeBodyMessage = """
    failed to fetch codex rate limits: Decode error for https://chatgpt.com/backend-api/wham/usage:
    unknown variant `prolite`, expected one of `guest`, `free`, `go`, `plus`, `pro`;
    content-type=application/json; body={
      "email": "prolite-test@example.com",
      "plan_type": "prolite",
      "rate_limit": {
        "allowed": true,
        "limit_reached": false,
        "primary_window": {
          "used_percent": "oops",
          "limit_window_seconds": 18000,
          "reset_at": 1776216359
        },
        "secondary_window": {
          "used_percent": 19,
          "limit_window_seconds": 604800,
          "reset_after_seconds": 187681,
          "reset_at": 1776395384
        }
      }
    }
    """

    private static let creditsOnlyDecodeMismatchBodyMessage = """
    failed to fetch codex rate limits: Decode error for https://chatgpt.com/backend-api/wham/usage:
    unknown variant `prolite`, expected one of `guest`, `free`, `go`, `plus`, `pro`;
    content-type=application/json; body={
      "email": "prolite-test@example.com",
      "plan_type": "prolite",
      "rate_limit": {
        "allowed": true,
        "limit_reached": false,
        "primary_window": {
          "used_percent": "oops",
          "limit_window_seconds": 18000,
          "reset_at": 1776216359
        }
      },
      "credits": {
        "has_credits": true,
        "unlimited": false,
        "overage_limit_reached": false,
        "balance": "14.5"
      }
    }
    """

    private func makeStubUsageFetcher(
        _ stubCLIPath: String,
        requestTimeoutSeconds: TimeInterval = 3.0) -> UsageFetcher
    {
        UsageFetcher(
            environment: [
                "PATH": "/usr/bin:/bin",
                "CODEX_CLI_PATH": stubCLIPath,
                "CODEXBAR_TEST_RPC_REQUEST_PATH": stubCLIPath + ".requests",
            ],
            initializeTimeoutSeconds: 20.0,
            requestTimeoutSeconds: requestTimeoutSeconds,
            // Absolute-interpreter fixtures must not capture the user's real login-shell PATH.
            codexExecutableResolver: { _, _ in
                CodexExecutableResolution(executable: stubCLIPath, loginPATH: [])
            })
    }

    private func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func makeJSONRPCStubCodexCLI(
        prefix: String,
        requireReadOnlyPrefix: Bool = false,
        rateLimitsResponseBody: String,
        accountResponseBody: String) throws -> String
    {
        let argsCheck = requireReadOnlyPrefix
            ? """
            if [ "$#" -lt 5 ] || [ "$1" != "-s" ] || [ "$2" != "read-only" ] || [ "$3" != "-a" ] \
            || [ "$4" != "never" ] || [ "$5" != "app-server" ]; then
              printf 'unexpected Codex arguments: %s\\n' "$*" >&2
              exit 64
            fi
            """
            : """
            case " $* " in
              *" app-server "*) ;;
              *) printf '%s\\n' "unexpected non app-server Codex invocation" >&2; exit 92 ;;
            esac
            """
        let rateLimitsLiteral = self.shellSingleQuoted(rateLimitsResponseBody)
        let accountLiteral = self.shellSingleQuoted(accountResponseBody)
        let exitAfterRateLimits = rateLimitsResponseBody.hasPrefix("\"error\":") ? "\n              exit 0" : ""
        let script = """
        #!/bin/sh
        \(argsCheck)

        id_key='"id":'
        extract_id() {
          rest=${1#*"$id_key"}
          while [ "${rest# }" != "$rest" ]; do
            rest=${rest# }
          done
          rest=${rest%%,*}
          rest=${rest%%\\}*}
          while [ "${rest% }" != "$rest" ]; do
            rest=${rest% }
          done
          id=$rest
        }

        while IFS= read -r line; do
          case "$line" in
            "")
              continue
              ;;
            *'"method":"initialized"'*|*'"method": "initialized"'*)
              continue
              ;;
          esac

          extract_id "$line"
          case "$line" in
            *'"method":"initialize"'*|*'"method": "initialize"'*)
              printf '{"id":%s,"result":{}}\\n' "$id"
              ;;
            *'"account/rateLimits/read"'*|*'"account\\/rateLimits\\/read"'*)
              printf '{"id":%s,%s}\\n' "$id" \(rateLimitsLiteral)\(exitAfterRateLimits)
              ;;
            *'"account/read"'*|*'"account\\/read"'*)
              printf '{"id":%s,%s}\\n' "$id" \(accountLiteral)
              exit 0
              ;;
            *)
              printf '{"id":%s,"result":{}}\\n' "$id"
              ;;
          esac
        done
        """
        let url = TestFixtureScratch.root
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: false)
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func makeDecodeMismatchStubCodexCLI(
        message: String = Self.decodeMismatchBodyMessage)
        throws -> String
    {
        let errorData = try JSONSerialization.data(withJSONObject: ["message": message])
        let errorJSON = String(bytes: errorData, encoding: .utf8) ?? "{}"
        let accountJSON =
            "\"result\":{\"account\":{\"type\":\"chatgpt\",\"email\":\"stub@example.com\"," +
            "\"planType\":\"prolite\"},\"requiresOpenaiAuth\":false}"
        return try self.makeJSONRPCStubCodexCLI(
            prefix: "codex-fallback-stub",
            rateLimitsResponseBody: "\"error\":\(errorJSON)",
            accountResponseBody: accountJSON)
    }

    private func makePlanOnlyStubCodexCLI(
        includeCredits: Bool = false,
        usagePlan: String? = "pro",
        accountPlan: String = "pro",
        includeWindows: Bool = false) throws -> String
    {
        let creditsSegment = includeCredits
            ? ",\"credits\":{\"hasCredits\":true,\"unlimited\":false,\"balance\":\"21\"}"
            : ""
        let windowsSegment = includeWindows
            ? ",\"primary\":{\"usedPercent\":12,\"windowDurationMins\":300}"
            : ""
        let planJSON = usagePlan.map { "\"\($0)\"" } ?? "null"
        let rateLimitsJSON =
            "\"result\":{\"rateLimits\":{\"planType\":\(planJSON)\(creditsSegment)\(windowsSegment)}}"
        let accountJSON =
            "\"result\":{\"account\":{\"type\":\"chatgpt\",\"email\":\"stub@example.com\"," +
            "\"planType\":\"\(accountPlan)\"},\"requiresOpenaiAuth\":false}"
        return try self.makeJSONRPCStubCodexCLI(
            prefix: "codex-plan-only-stub",
            requireReadOnlyPrefix: true,
            rateLimitsResponseBody: rateLimitsJSON,
            accountResponseBody: accountJSON)
    }

    private func makeCreditsOnlyStubCodexCLI() throws -> String {
        let rateLimitsJSON =
            "\"result\":{\"rateLimits\":{\"credits\":{\"hasCredits\":true,\"unlimited\":false,\"balance\":\"21\"}}}"
        let accountJSON =
            "\"result\":{\"account\":{\"type\":\"chatgpt\",\"email\":\"stub@example.com\"," +
            "\"planType\":\"pro\"},\"requiresOpenaiAuth\":false}"
        return try self.makeJSONRPCStubCodexCLI(
            prefix: "codex-credits-only-stub",
            rateLimitsResponseBody: rateLimitsJSON,
            accountResponseBody: accountJSON)
    }

    private func makeHungRateLimitsStubCodexCLI() throws -> String {
        let script = """
        #!/bin/sh
        case " $* " in
          *" app-server "*) ;;
          *) printf '%s\\n' "unexpected non app-server Codex invocation" >&2; exit 92 ;;
        esac

        while IFS= read -r line; do
          case "$line" in
            *'"method":"initialized"'*|*'"method": "initialized"'*)
              ;;
            *'"method":"initialize"'*|*'"method": "initialize"'*)
              printf '%s\\n' '{"id":1,"result":{}}'
              ;;
            *'"account/rateLimits/read"'*|*'"account\\/rateLimits\\/read"'*)
              printf '%s\\n' 'account/rateLimits/read' >> "$CODEXBAR_TEST_RPC_REQUEST_PATH"
              exec /bin/sleep 5
              ;;
            *)
              printf '%s\\n' '{"id":1,"result":{}}'
              ;;
          esac
        done
        """
        let url = TestFixtureScratch.root
            .appendingPathComponent("codex-hung-stub-\(UUID().uuidString)", isDirectory: false)
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }
}
