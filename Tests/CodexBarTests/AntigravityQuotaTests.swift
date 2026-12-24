import Foundation
import Testing
@testable import CodexBarCore

struct AntigravityQuotaTests {
    private static let legacyQuotaOutput = """
    {
        "status": "SUCCESS",
        "num_turns": 0,
        "duration_seconds": 0,
        "response": "Synthetic quota summary",
        "command": {"name": "usage", "data": {"groups": [
            {"name": "Gemini Models", "buckets": [
                {"id": "shared", "name": "Broken reset", "window": "5h", "remaining_fraction": 0, "reset_time": 123},
                {"id": "shared", "name": "Session", "window": "5h", "remaining_fraction": 0.75},
                null
            ]},
            {"name": "Other models", "buckets": [
                {"id": "bad", "name": "Broken flag", "window": "weekly", "remaining_fraction": 0, "disabled": "true"},
                {"id": "disabled", "name": "Disabled", "window": "weekly", "remaining_fraction": 0, "disabled": true},
                {"id": "expired", "name": "Expired", "window": "weekly", "remaining_fraction": 0,
                 "reset_time": "2025-01-01T00:00:00Z"},
                {"id": "weekly-a", "name": "Weekly", "window": "weekly", "remaining_fraction": 0.75},
                {"id": "weekly-b", "name": "Weekly", "window": "7d", "remaining_fraction": 0.5,
                 "reset_time": "2090-01-01T00:00:00.456Z"}
            ]}
        ]}}
    }
    """

    /// Recorded by Jones Code from agy 1.5.22, with partial and additive fields alongside the original buckets.
    private static let agy1522QuotaOutput = """
    {
        "conversation_id": "",
        "status": "SUCCESS",
        "response": "",
        "command": {"name": "usage", "data": {"groups": [
            {"buckets": "malformed"},
            {"name": "Gemini Models", "models": ["future-model"], "buckets": [
                {"id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
                 "remaining_fraction": 0.4327886402606964, "reset_time": "2026-12-08T06:54:52Z",
                 "future_metadata": {"remaining_amount": 300}},
                {"id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h",
                 "remaining_fraction": 0, "reset_time": "2026-12-02T20:37:12Z"},
                {"id": "no-window", "remaining_fraction": 0}
            ]},
            {"name": "Claude and GPT models", "buckets": [
                {"id": "3p-5h", "name": "Five Hour Limit Remaining", "window": "5h",
                 "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"}
            ]},
            {"name": "No buckets"}
        ]}}
    }
    """

    @Test
    func `parses recorded agy 1.5.22 quota before and after the active session reset`() throws {
        let formatter = ISO8601DateFormatter()
        let beforeReset = try #require(formatter.date(from: "2026-12-02T20:00:00Z"))
        let afterReset = try #require(formatter.date(from: "2026-12-02T21:00:00Z"))
        let sessionReset = try #require(formatter.date(from: "2026-12-02T20:37:12Z"))
        let weeklyReset = try #require(formatter.date(from: "2026-12-08T06:54:52Z"))

        let active = try AntigravityQuota.parse(Self.agy1522QuotaOutput, now: beforeReset)
        #expect(active.primary?.usedPercent == 100)
        #expect(active.primary?.resetsAt == sessionReset)

        let namelessGroup = Self.agy1522QuotaOutput.replacingOccurrences(
            of: #""name": "Claude and GPT models", "#,
            with: "")
        let expired = try AntigravityQuota.parse(namelessGroup, now: afterReset)
        #expect(expired.primary == nil)
        #expect(expired.secondary?.usedPercent == (1 - 0.4327886402606964) * 100)
        #expect(expired.secondary?.windowMinutes == 10080)
        #expect(expired.secondary?.resetsAt == weeklyReset)

        let untouchedGemini = namelessGroup.replacingOccurrences(
            of: "2026-12-02T20:37:12Z",
            with: "1970-01-01T00:00:00Z")
        let untouched = try AntigravityQuota.parse(untouchedGemini, now: afterReset)
        #expect(untouched.primary?.usedPercent == 0)
        #expect(untouched.primary?.windowMinutes == 300)
        #expect(untouched.primary?.resetsAt == nil)
    }

    @Test(arguments: [0.25, 0.75])
    func `pins the displayed pools to Gemini regardless of competing usage`(geminiRemaining: Double) throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let output = """
        {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[
            {"name":"Gemini Models","buckets":[
                {"id":"gemini-weekly","name":"Weekly","window":"weekly","remaining_fraction":\(geminiRemaining),
                 "reset_time":"2030-01-01T00:00:00.456Z"},
                {"id":"gemini-5h","name":"Five-hour","window":"5h","remaining_fraction":0.75,
                 "reset_time":"2030-01-01T05:00:00Z"},
                {"id":"other-5h","name":"Other five-hour","window":"5h","remaining_fraction":0.125},
                {"id":"credits","name":"Credits","window":"rolling","remaining_amount":30}
            ]},
            {"name":"Claude and GPT models","buckets":[
                {"id":"3p-weekly","name":"Weekly","window":"weekly","remaining_fraction":0.5,
                 "reset_time":"2030-01-02T00:00:00Z"},
                {"id":"3p-5h","name":"Five-hour","window":"5h","remaining_fraction":0,
                 "reset_time":"2030-01-01T10:00:00Z"},
                {"id":"other-weekly","name":"Weekly","window":"weekly","remaining_fraction":0.125},
                {"id":"disabled","name":"Disabled","window":"weekly","remaining_fraction":0.1,"disabled":true},
                {"id":"expired","name":"Expired","window":"weekly","remaining_fraction":0,
                 "reset_time":"2025-01-01T00:00:00Z"}
            ]}
        ]}}}
        """

        let snapshot = try AntigravityQuota.parse(output, now: now)
        #expect(snapshot.updatedAt == now)
        #expect(snapshot.identity == nil)
        #expect(snapshot.primary == RateWindow(
            usedPercent: 25,
            windowMinutes: 300,
            resetsAt: Date(timeIntervalSince1970: 1_893_474_000),
            resetDescription: nil))
        #expect(snapshot.secondary?.usedPercent == (1 - geminiRemaining) * 100)
        #expect(snapshot.secondary?.windowMinutes == 10080)
        #expect(snapshot.secondary?.resetsAt?.timeIntervalSince1970 == 1_893_456_000.456)
        #expect(snapshot.extraRateWindows == nil)
    }

    @Test
    func `excludes third party quotas from both cadence fallbacks`() throws {
        let output = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
            {"buckets":[
                {"id":"legacy-session","window":"5h","remaining_fraction":0.5},
                {"id":"3p-5h","window":"5h","remaining_fraction":0},
                {"id":"3p-weekly","window":"weekly","remaining_fraction":0}
            ]}
        ]}}}
        """

        let snapshot = try AntigravityQuota.parse(output)
        #expect(snapshot.primary?.usedPercent == 50)
        #expect(snapshot.primary?.windowMinutes == 300)
        #expect(snapshot.secondary == nil)
        #expect(snapshot.extraRateWindows == nil)

        let weeklyFallback = output.replacingOccurrences(
            of: #"{"id":"legacy-session","window":"5h""#,
            with: #"{"id":"legacy-weekly","window":"weekly""#)
        let weekly = try AntigravityQuota.parse(weeklyFallback)
        #expect(weekly.primary == nil)
        #expect(weekly.secondary?.usedPercent == 50)
        #expect(weekly.secondary?.windowMinutes == 10080)
        #expect(weekly.extraRateWindows == nil)

        let thirdPartyOnly = output.replacingOccurrences(of: "legacy-session", with: "3p-legacy-session")
        #expect(throws: AntigravityQuotaError.noQuota) { try AntigravityQuota.parse(thirdPartyOnly) }
    }

    @Test
    func `requires zero turns only on the legacy route`() throws {
        let nonzeroTurns = Self.legacyQuotaOutput.replacingOccurrences(of: #""num_turns": 0"#, with: #""num_turns": 1"#)
        #expect(try AntigravityQuota.parse(nonzeroTurns).primary?.usedPercent == 25)
        for output in [
            nonzeroTurns,
            Self.agy1522QuotaOutput,
            Self.legacyQuotaOutput.replacingOccurrences(of: #""status": "SUCCESS""#, with: #""status": "ERROR""#),
            Self.legacyQuotaOutput.replacingOccurrences(of: #""name": "usage""#, with: #""name": "other""#),
            #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[]}}}"#,
            #"{"status":"SUCCESS","num_turns":0}"#,
            #"{"status":"ERROR","num_turns":0}"#,
        ] {
            #expect(throws: (any Error).self) { try AntigravityQuota.parse(output, route: .headless) }
        }
    }

    @Test(arguments: [
        "Antigravity CLI 1.1.11", "1.5.21", "v1.5.22", "1.5.25", "1.1.10", "not found",
    ])
    func `selects the read-only command from a known version`(version: String) async throws {
        let directory = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let binary = directory.appendingPathComponent("agy")
        let invocations = directory.appendingPathComponent("invocations")
        let script = """
        #!/bin/sh
        [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] || exit 1
        printf '%s\\n' "$*" >> "$INVOCATIONS"
        case "$*" in
          --version) printf '%s\\n' "$FIXTURE_VERSION" ;;
          'usage --json'|'\u{2D}p /usage --output-format json')
            if [ "$FAIL_DIRECT" = true ] && [ "$1" = usage ]; then exit 1; fi
            printf '%s\\n' "$FIXTURE_QUOTA" ;;
          *) exit 2 ;;
        esac
        """
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let direct = version == "v1.5.22" || version == "1.5.25"
        let output = direct
            ? Self.legacyQuotaOutput.replacingOccurrences(of: #""num_turns": 0,"#, with: "")
            : Self.legacyQuotaOutput
        var environment = [
            "ANTIGRAVITY_CLI_PATH": binary.path,
            "INVOCATIONS": invocations.path,
            "FIXTURE_VERSION": version,
            "FIXTURE_QUOTA": output,
        ]

        let cache = AntigravityVersionCache()
        switch version {
        case "1.1.10", "not found":
            await #expect(throws: AntigravityQuotaError.updateCLI) {
                try await AntigravityQuota.fetch(environment: environment, versionCache: cache)
            }
            #expect(try String(contentsOf: invocations, encoding: .utf8) == "--version\n")
        default:
            let snapshot = try await AntigravityQuota.fetch(environment: environment, versionCache: cache)
            #expect(snapshot.identity == nil)
            #expect(snapshot.primary?.usedPercent == 25)
            #expect(snapshot.secondary?.usedPercent == 50)
            let expected = direct ? "usage --json" : "-p /usage --output-format json"
            #expect(try String(contentsOf: invocations, encoding: .utf8) == "--version\n\(expected)\n")
            if direct {
                environment["FAIL_DIRECT"] = "true"
                await #expect(throws: AntigravityQuotaError.commandFailed) {
                    try await AntigravityQuota.fetch(environment: environment, versionCache: cache)
                }
                // The unchanged executable's version is reused, and the failed direct command is not
                // retried through the headless prompt route.
                let log = try String(contentsOf: invocations, encoding: .utf8)
                #expect(log == "--version\nusage --json\nusage --json\n")
            }
        }
    }

    @Test
    func `normalizes the retired OAuth source and preserves the opt-in`() {
        let config = CodexBarConfig(providers: [
            ProviderConfig(id: .antigravity, enabled: true, source: .oauth),
        ]).normalized()
        #expect(config.providerConfig(for: .antigravity)?.source == .auto)
        #expect(config.providerConfig(for: .antigravity)?.enabled == true)
        #expect(!AntigravityProviderDescriptor.descriptor.fetchPlan.sourceModes.contains(.oauth))
    }

    @Test
    func `uses standard session and weekly labels without duplicating bucket rows`() throws {
        let descriptor = AntigravityProviderDescriptor.descriptor
        #expect(descriptor.metadata.sessionLabel == "Session")
        #expect(descriptor.metadata.weeklyLabel == "Weekly")

        let output = """
        {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[
            {"name":"Gemini Models","buckets":[
                {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.91},
                {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.97}
            ]}
        ]}}}
        """
        let snapshot = try AntigravityQuota.parse(output)
        #expect(snapshot.extraRateWindows == nil)
        #expect(descriptor.presentation.extraRateWindows(snapshot: snapshot).isEmpty)
    }
}
