import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

@MainActor
struct ClaudeWeeklyOnlyUsageTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test
    func `ClaudeStatusProbe parses weekly only usage without stealing weekly as session`() throws {
        let usageText = [
            "Settings:  Status   Config   Usage",
            "",
            "Current week (all models)",
            "██████████████████████████████████████████████░░░░  4% used",
            "Resets Fri 6:59pm (America/New_York)",
            "",
            "Current week (Fable only)",
            "█████████████████████████████████████████████████░  1% used",
            "Resets Fri 6:59pm (America/New_York)",
        ].joined(separator: "\n")
        let parsed = try ClaudeStatusProbe.parse(text: usageText)
        #expect(parsed.sessionPercentLeft == nil)
        #expect(parsed.weeklyPercentLeft == 96)
        #expect(parsed.primaryResetDescription == nil)
        #expect(parsed.secondaryResetDescription == "Fri 6:59pm (America/New_York)")
        #expect(parsed.extraRateWindows.count == 1)
        #expect(parsed.extraRateWindows.first?.title == "Fable only")
    }

    @Test
    func `OAuth weekly only payload strips duplicate weekly from UsageSnapshot primary`() throws {
        let json = """
        {
          "seven_day": { "utilization": 4, "resets_at": "2025-12-29T23:00:00.000Z" },
          "seven_day_sonnet": { "utilization": 1, "resets_at": "2025-12-29T23:00:00.000Z" }
        }
        """
        let raw = try ClaudeUsageFetcher._mapOAuthUsageForTesting(Data(json.utf8))
        let snapshot = ClaudeOAuthFetchStrategy._snapshotForTesting(from: raw)

        #expect(snapshot.primary == nil)
        #expect(snapshot.secondary?.usedPercent == 4)
        #expect(snapshot.tertiary?.usedPercent == 1)
    }

    @Test
    func `menu card omits synthetic placeholder session and displays weekly only`() throws {
        let metadata = try #require(ProviderDefaults.metadata[.claude])
        let snapshot = UsageSnapshot(
            primary: RateWindow(
                usedPercent: 0,
                windowMinutes: 300,
                resetsAt: nil,
                resetDescription: nil,
                isSyntheticPlaceholder: true),
            secondary: RateWindow(
                usedPercent: 4,
                windowMinutes: 10080,
                resetsAt: Self.now.addingTimeInterval(5 * 86400),
                resetDescription: nil),
            updatedAt: Self.now)

        let model = UsageMenuCardView.Model.make(.init(
            provider: .claude,
            metadata: metadata,
            snapshot: snapshot,
            credits: nil,
            creditsError: nil,
            dashboard: nil,
            dashboardError: nil,
            tokenSnapshot: nil,
            tokenError: nil,
            account: AccountInfo(email: nil, plan: nil),
            isRefreshing: false,
            lastError: nil,
            usageBarsShowUsed: false,
            resetTimeDisplayStyle: .countdown,
            tokenCostUsageEnabled: false,
            showOptionalCreditsAndExtraUsage: false,
            hidePersonalInfo: false,
            now: Self.now))

        #expect(model.metrics.map(\.title) == ["Weekly"])
        #expect(model.metrics.first?.percent == 96)
    }

    @Test
    func `menu bar metric resolver skips synthetic placeholder session and resolves weekly`() {
        let weekly = RateWindow(
            usedPercent: 4,
            windowMinutes: 10080,
            resetsAt: Self.now.addingTimeInterval(5 * 86400),
            resetDescription: nil)
        let snapshot = UsageSnapshot(
            primary: RateWindow(
                usedPercent: 0,
                windowMinutes: 300,
                resetsAt: nil,
                resetDescription: nil,
                isSyntheticPlaceholder: true),
            secondary: weekly,
            updatedAt: Self.now)

        let automatic = MenuBarMetricWindowResolver.rateWindow(
            preference: .automatic,
            provider: .claude,
            snapshot: snapshot,
            now: Self.now)
        let combined = MenuBarMetricWindowResolver.rateWindow(
            preference: .primaryAndSecondary,
            provider: .claude,
            snapshot: snapshot,
            now: Self.now)

        #expect(automatic == weekly)
        #expect(combined == weekly)
    }

    @Test
    func `AccountMenuLayoutPlanner uses weekly only for Claude headroom`() {
        let weeklyOnly = ProviderAccountUsageSnapshot(
            id: ProviderAccountIdentity(source: "claude-native-profile", opaqueID: "jace"),
            provider: .claude,
            displayLabel: "Jace",
            isActive: false,
            snapshot: UsageSnapshot(
                primary: nil,
                secondary: RateWindow(
                    usedPercent: 4,
                    windowMinutes: 10080,
                    resetsAt: Self.now.addingTimeInterval(5 * 86400),
                    resetDescription: nil),
                updatedAt: Self.now),
            error: nil,
            sourceLabel: "claude")
        let sessionOnly = ProviderAccountUsageSnapshot(
            id: ProviderAccountIdentity(source: "claude-native-profile", opaqueID: "default"),
            provider: .claude,
            displayLabel: "Malcolm",
            isActive: false,
            snapshot: UsageSnapshot(
                primary: RateWindow(
                    usedPercent: 5,
                    windowMinutes: 300,
                    resetsAt: Self.now.addingTimeInterval(4 * 3600),
                    resetDescription: nil),
                secondary: nil,
                updatedAt: Self.now),
            error: nil,
            sourceLabel: "claude")

        #expect(AccountMenuLayoutPlanner.headroomPercent(for: weeklyOnly) == 96)
        #expect(AccountMenuLayoutPlanner.headroomPercent(for: sessionOnly) == nil)
    }
}
