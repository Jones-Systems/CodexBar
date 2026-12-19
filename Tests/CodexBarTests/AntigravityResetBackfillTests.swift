import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

@MainActor
struct AntigravityResetBackfillTests {
    @Test
    func `refresh leaves untouched Gemini quota without the previous third party reset`() async throws {
        let settings = testSettingsStore(
            suiteName: "AntigravityResetBackfillTests",
            config: testConfig(enabledProviders: [.antigravity]),
            prepareDefaults: { $0.set(false, forKey: "openAIWebAccessEnabled") })
        settings.refreshFrequency = .manual
        settings.statusChecksEnabled = false
        let store = UsageStore(
            fetcher: UsageFetcher(environment: [:]),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: [:])
        let now = Date()
        let cachedReset = now.addingTimeInterval(86400)
        store.lastKnownResetSnapshots[.antigravity] = UsageSnapshot(
            primary: nil,
            secondary: RateWindow(usedPercent: 66, windowMinutes: 10080, resetsAt: cachedReset, resetDescription: nil),
            updatedAt: now.addingTimeInterval(-60))
        let fresh = try AntigravityQuota.parse(
            """
            {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[
                {"id":"gemini-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
            ]}]}}}
            """,
            now: now)
        store._test_providerFetchOutcomeOverride = { _ in
            ProviderFetchOutcome(
                result: .success(ProviderFetchResult(
                    usage: fresh,
                    credits: nil,
                    dashboard: nil,
                    sourceLabel: "fixture",
                    strategyID: "fixture",
                    strategyKind: .cli)),
                attempts: [])
        }

        await store.refreshProvider(.antigravity)

        let published = try #require(store.snapshot(for: .antigravity)?.secondary)
        #expect(published.usedPercent == 0)
        #expect(published.resetsAt == nil)
        #expect(store.lastKnownResetSnapshots[.antigravity]?.secondary == published)
    }
}
