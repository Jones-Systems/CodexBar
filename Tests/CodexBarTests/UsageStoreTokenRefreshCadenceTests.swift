import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct UsageStoreTokenRefreshCadenceTests {
    @Test(arguments: [
        (RefreshFrequency.oneMinute, 900.0),
        (.twoMinutes, 900.0),
        (.fiveMinutes, 900.0),
        (.fifteenMinutes, 900.0),
        (.thirtyMinutes, 1800.0),
    ])
    func `fixed refresh frequencies derive a widget-safe token TTL`(
        frequency: RefreshFrequency,
        expectedSeconds: TimeInterval)
    {
        #expect(UsageStore.tokenFetchTTL(for: frequency) == expectedSeconds)
    }

    @Test(arguments: [RefreshFrequency.adaptive, .adaptiveAgentAware])
    func `adaptive refresh frequencies honor the fifteen minute token floor`(frequency: RefreshFrequency) {
        #expect(UsageStore.tokenFetchTTL(for: frequency) == TimeInterval(15 * 60))
    }

    @Test
    func `manual refresh disables the automatic token cadence`() {
        #expect(UsageStore.tokenFetchTTL(for: .manual) == nil)
    }

    @Test(arguments: [
        (RefreshFrequency.oneMinute, 1800.0),
        (.fiveMinutes, 1800.0),
        (.fifteenMinutes, 1800.0),
        (.thirtyMinutes, 1800.0),
    ])
    func `global low power mode clamps automatic token scans to thirty minutes`(
        frequency: RefreshFrequency,
        expectedSeconds: TimeInterval)
    {
        #expect(UsageStore.tokenFetchTTL(
            for: frequency,
            lowPowerModeEnabled: true) == expectedSeconds)
    }

    @Test
    func `global low power mode preserves manual token refresh`() {
        #expect(UsageStore.tokenFetchTTL(
            for: .manual,
            lowPowerModeEnabled: true) == nil)
    }

    @Test(arguments: [RefreshFrequency.oneMinute, .twoMinutes, .fiveMinutes])
    func `fast provider refreshes cannot rescan local cost within fifteen minutes`(
        frequency: RefreshFrequency) async throws
    {
        let settings = testSettingsStore(suiteName: "UsageStoreTokenRefreshCadenceTests-\(frequency.rawValue)")
        settings.refreshFrequency = frequency
        settings.costUsageEnabled = true
        settings.providerDetectionCompleted = true
        let metadata = try #require(ProviderRegistry.shared.metadata[.codex])
        settings.setProviderEnabled(provider: .codex, metadata: metadata, enabled: true)
        let store = UsageStore(
            fetcher: UsageFetcher(environment: [:]),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: [:])
        let now = Date()
        settings.costUsageBucketTimeZoneIdentifier = Self.timeZoneIdentifierAwayFromMidnight(at: now)
        store._setTokenSnapshotForTesting(Self.tokenSnapshot(updatedAt: now), provider: .codex)
        store.lastTokenFetchScope[.codex] = store.tokenSnapshotScopeSignature(for: .codex)
        var scanCount = 0
        store._test_tokenUsageRefreshOverride = { _, _ in scanCount += 1 }

        store.lastTokenFetchAt[.codex] = now.addingTimeInterval(-14 * 60)
        await store.refreshTokenUsage(.codex, force: false)
        #expect(scanCount == 0)

        store.lastTokenFetchAt[.codex] = now.addingTimeInterval(-15 * 60 - 1)
        await store.refreshTokenUsage(.codex, force: false)
        #expect(scanCount == 1)
    }

    @Test
    func `token cost from yesterday or a later clock is not reused`() {
        let settings = testSettingsStore(suiteName: "UsageStoreTokenRefreshCadenceTests-day")
        settings.refreshFrequency = .fiveMinutes
        settings.costUsageEnabled = true
        settings.costUsageBucketTimeZoneIdentifier = "GMT"
        let store = UsageStore(
            fetcher: UsageFetcher(environment: [:]),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: [:])
        let midnight = Date(timeIntervalSince1970: 1_768_435_200)
        store._setTokenSnapshotForTesting(Self.tokenSnapshot(updatedAt: midnight), provider: .codex)
        let scope = store.tokenSnapshotScopeSignature(for: .codex)
        store.lastTokenFetchScope[.codex] = scope
        func reuses(fetchedAt: TimeInterval, now: TimeInterval) -> Bool {
            store.lastTokenFetchAt[.codex] = midnight.addingTimeInterval(fetchedAt)
            return store.tokenRefreshCanReuseCurrentSnapshot(
                provider: .codex,
                now: midnight.addingTimeInterval(now),
                costScopeSignature: scope)
        }

        let sameDay = reuses(fetchedAt: 60, now: 360)
        let acrossMidnight = reuses(fetchedAt: -60, now: 60)
        let clockSetBack = reuses(fetchedAt: 7200, now: 3600)
        #expect(sameDay)
        #expect(!acrossMidnight)
        #expect(!clockSetBack)
    }

    /// A new day always allows another scan, so the interval test must not straddle midnight.
    private static func timeZoneIdentifierAwayFromMidnight(at date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return (1..<23).contains(calendar.component(.hour, from: date)) ? "GMT" : "Asia/Tokyo"
    }

    private static func tokenSnapshot(updatedAt: Date) -> CostUsageTokenSnapshot {
        CostUsageTokenSnapshot(
            sessionTokens: 1,
            sessionCostUSD: 0.01,
            last30DaysTokens: 1,
            last30DaysCostUSD: 0.01,
            daily: [],
            updatedAt: updatedAt)
    }
}
