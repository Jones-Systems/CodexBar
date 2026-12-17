import Foundation
import Testing
@testable import CodexBarCore

struct AntigravityQuotaTests {
    private static let directQuotaOutput = """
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

    @Test
    func `parses reported quota buckets and preserves unknown identity`() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let output = """
        {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[
            {"name":"Gemini Models","buckets":[
                {"id":"gemini-weekly","name":"Weekly","window":"weekly","remaining_fraction":0.75,
                 "reset_time":"2030-01-01T00:00:00.456Z"},
                {"id":"gemini-5h","name":"Five-hour","window":"5h","remaining_fraction":0},
                {"id":"credits","name":"Credits","window":"rolling","remaining_amount":30}
            ]},
            {"name":"Other models","buckets":[
                {"id":"other-weekly","name":"Weekly","window":"weekly","remaining_fraction":0.5,
                 "reset_time":"2030-01-01T00:00:00.456Z"},
                {"id":"disabled","name":"Disabled","window":"weekly","remaining_fraction":0.1,"disabled":true},
                {"id":"expired","name":"Expired","window":"weekly","remaining_fraction":0,
                 "reset_time":"2025-01-01T00:00:00Z"}
            ]}
        ]}}}
        """

        let snapshot = try AntigravityQuota.parse(output, now: now)
        #expect(snapshot.updatedAt == now)
        #expect(snapshot.identity == nil)
        #expect(snapshot.primary?.usedPercent == 100)
        #expect(snapshot.secondary?.usedPercent == 50)
        #expect(snapshot.secondary?.resetsAt?.timeIntervalSince1970 == 1_893_456_000.456)
        #expect(snapshot.extraRateWindows == nil)
    }

    @Test
    func `accepts only the read-only response`() {
        for output in [
            Self.directQuotaOutput.replacingOccurrences(of: #""num_turns": 0"#, with: #""num_turns": 1"#),
            Self.directQuotaOutput.replacingOccurrences(of: #""status": "SUCCESS""#, with: #""status": "ERROR""#),
            Self.directQuotaOutput.replacingOccurrences(of: #""name": "usage""#, with: #""name": "other""#),
            #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[]}}}"#,
            #"{"status":"SUCCESS","num_turns":0}"#,
            #"{"status":"ERROR","num_turns":0}"#,
        ] {
            #expect(throws: (any Error).self) { try AntigravityQuota.parse(output) }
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
        var environment = [
            "ANTIGRAVITY_CLI_PATH": binary.path,
            "INVOCATIONS": invocations.path,
            "FIXTURE_VERSION": version,
            "FIXTURE_QUOTA": Self.directQuotaOutput,
        ]

        switch version {
        case "1.1.10", "not found":
            await #expect(throws: (any Error).self) { try await AntigravityQuota.fetch(environment: environment) }
            #expect(try String(contentsOf: invocations, encoding: .utf8) == "--version\n")
        default:
            let snapshot = try await AntigravityQuota.fetch(environment: environment)
            #expect(snapshot.identity == nil)
            #expect(snapshot.primary?.usedPercent == 25)
            #expect(snapshot.secondary?.usedPercent == 50)
            let direct = version == "v1.5.22" || version == "1.5.25"
            let expected = direct ? "usage --json" : "-p /usage --output-format json"
            #expect(try String(contentsOf: invocations, encoding: .utf8) == "--version\n\(expected)\n")
            if direct {
                environment["FAIL_DIRECT"] = "true"
                await #expect(throws: (any Error).self) { try await AntigravityQuota.fetch(environment: environment) }
                let log = try String(contentsOf: invocations, encoding: .utf8)
                #expect(log == "--version\nusage --json\n--version\nusage --json\n")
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
