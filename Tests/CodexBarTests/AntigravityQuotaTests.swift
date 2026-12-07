import Foundation
import Testing
@testable import CodexBarCore

struct AntigravityQuotaTests {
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
    func `accepts only the read-only response and requires a supported CLI version`() {
        #expect(AntigravityQuota.supportsQuotaCommand("Antigravity CLI 1.1.11\n"))
        #expect(AntigravityQuota.supportsQuotaCommand("1.5.21\n"))
        #expect(!AntigravityQuota.supportsQuotaCommand("1.1.10"))
        #expect(!AntigravityQuota.supportsQuotaCommand("not found"))
        for output in [
            #"{"status":"SUCCESS","num_turns":1,"command":{"name":"usage","data":{"groups":[]}}}"#,
            #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[]}}}"#,
            #"{"status":"SUCCESS","num_turns":0}"#,
            #"{"status":"ERROR","num_turns":0}"#,
        ] {
            #expect(throws: (any Error).self) { try AntigravityQuota.parse(output) }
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
