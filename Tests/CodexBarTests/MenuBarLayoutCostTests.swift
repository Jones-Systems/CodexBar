import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

@Suite(.serialized)
@MainActor
struct MenuBarLayoutCostTests {
    @Test
    func `the 30 day cost covers 30 days when a longer history is kept`() {
        let now = Date()
        let harness = Self.makeHarness(suite: "MenuBarLayoutCostTests-long-history")
        defer { harness.controller.releaseStatusItemsForTesting() }
        harness.settings.costUsageHistoryDays = 90
        let calendar = harness.settings.costUsageBucketCalendar
        harness.store._setTokenSnapshotForTesting(
            Self.costs([0: 1, 29: 2, 30: 4, 89: 8], historyDays: 90, now: now, calendar: calendar),
            provider: .claude)

        #expect(harness.controller.menuBarLayoutCosts(provider: .claude, now: now).last30DaysUSD == 3)
        #expect(harness.preview.metrics.cost30dUSD == 3)
        #expect(harness.preview.cost30d == "$3.00")
    }

    @Test
    func `a shorter history is not shown as the 30 day cost`() {
        let now = Date()
        let harness = Self.makeHarness(suite: "MenuBarLayoutCostTests-short-history")
        defer { harness.controller.releaseStatusItemsForTesting() }
        harness.settings.costUsageHistoryDays = 7
        let calendar = harness.settings.costUsageBucketCalendar
        harness.store._setTokenSnapshotForTesting(
            Self.costs([0: 1, 6: 2], historyDays: 7, now: now, calendar: calendar),
            provider: .claude)

        let costs = harness.controller.menuBarLayoutCosts(provider: .claude, now: now)
        #expect(costs.todayUSD == 1)
        #expect(costs.last30Days == nil)
        #expect(costs.last30DaysUSD == nil)
        #expect(harness.preview.cost30d == nil)
        #expect(harness.preview.metrics.cost30dUSD == nil)
    }

    @Test
    func `a 30 day history keeps its own total`() {
        let now = Date()
        let harness = Self.makeHarness(suite: "MenuBarLayoutCostTests-default-history")
        defer { harness.controller.releaseStatusItemsForTesting() }
        harness.settings.costUsageHistoryDays = 30
        let calendar = harness.settings.costUsageBucketCalendar
        harness.store._setTokenSnapshotForTesting(
            Self.costs([0: 1, 29: 2], historyDays: 30, now: now, calendar: calendar),
            provider: .claude)

        #expect(harness.controller.menuBarLayoutCosts(provider: .claude, now: now).last30DaysUSD == 3)
        #expect(harness.preview.metrics.cost30dUSD == 3)
    }

    @Test
    func `the cost of today follows the saved time zone`() throws {
        let now = Date()
        // One of these is always on another date than this computer.
        let farZones = ["Pacific/Kiritimati", "Pacific/Pago_Pago"]
        let zone = farZones.first {
            CostUsageLocalDay.key(from: now, calendar: CostUsageBucketTimeZone.calendar(identifier: $0))
                != CostUsageLocalDay.key(from: now)
        }
        let away = try #require(zone)
        let harness = Self.makeHarness(suite: "MenuBarLayoutCostTests-saved-time-zone")
        defer { harness.controller.releaseStatusItemsForTesting() }
        harness.settings.costUsageBucketTimeZoneIdentifier = away
        let calendar = harness.settings.costUsageBucketCalendar
        harness.store._setTokenSnapshotForTesting(
            Self.costs([0: 1, 1: 2], historyDays: 30, now: now, calendar: calendar),
            provider: .claude)

        #expect(harness.controller.menuBarLayoutCosts(provider: .claude, now: now).todayUSD == 1)
        #expect(harness.preview.metrics.costTodayUSD == 1)
    }

    private struct Harness {
        let settings: SettingsStore
        let store: UsageStore
        let controller: StatusItemController

        @MainActor var preview: MenuBarLayoutRenderData {
            MenuBarLayoutPreview(
                layout: MenuBarLayout(lines: [[.costToday, .cost30d]]),
                provider: .claude,
                settings: self.settings,
                store: self.store)
                .liveData(
                    provider: .claude,
                    snapshot: UsageSnapshot(primary: nil, secondary: nil, updatedAt: Date()))
        }
    }

    private static func makeHarness(suite: String) -> Harness {
        let settings = testSettingsStore(suiteName: suite)
        settings.statusChecksEnabled = false
        settings.refreshFrequency = .manual
        settings.preferredCurrencyCode = "USD"
        if let metadata = ProviderRegistry.shared.metadata[.claude] {
            settings.setProviderEnabled(provider: .claude, metadata: metadata, enabled: true)
        }
        let fetcher = UsageFetcher(environment: [:])
        let store = UsageStore(
            fetcher: fetcher,
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            environmentBase: [:])
        let controller = StatusItemController(
            store: store,
            settings: settings,
            account: AccountInfo(email: nil, plan: nil),
            updater: DisabledUpdaterController(),
            preferencesSelection: PreferencesSelection(),
            statusBar: testStatusBar())
        return Harness(settings: settings, store: store, controller: controller)
    }

    /// Costs by how many days ago they were made.
    private static func costs(
        _ costs: [Int: Double],
        historyDays: Int,
        now: Date,
        calendar: Calendar) -> CostUsageTokenSnapshot
    {
        CostUsageTokenSnapshot(
            sessionTokens: nil,
            sessionCostUSD: nil,
            last30DaysTokens: nil,
            last30DaysCostUSD: costs.values.reduce(0, +),
            historyDays: historyDays,
            daily: costs.sorted { $0.key > $1.key }.map { daysAgo, cost in
                let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
                return CostUsageDailyReport.Entry(
                    date: CostUsageLocalDay.key(from: day, calendar: calendar),
                    inputTokens: nil,
                    outputTokens: nil,
                    totalTokens: nil,
                    costUSD: cost,
                    modelsUsed: nil,
                    modelBreakdowns: nil)
            },
            updatedAt: now)
    }
}
