import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

@MainActor
struct ClaudeWeeklyOnlyUsageTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test
    nonisolated func `ClaudeStatusProbe parses weekly only usage without stealing weekly as session`() async throws {
        let usageText = [
            "Settings:  Status   Config   Usage",
            "Resume session",
            "Session ID: abc123",
            "",
            "Current week (all models)",
            "██████████████████████████████████████████████░░░░  4% used",
            "Resets Fri 6:59pm (America/New_York)",
            "",
            "Current week (Fable only)",
            "█████████████████████████████████████████████████░  1% used",
            "Resets Fri 6:59pm (America/New_York)",
            "Esc to close session",
        ].joined(separator: "\n")
        let parsed = try ClaudeStatusProbe.parse(text: usageText)
        #expect(parsed.sessionPercentLeft == nil)
        #expect(parsed.weeklyPercentLeft == 96)
        #expect(parsed.primaryResetDescription == nil)
        #expect(parsed.secondaryResetDescription == "Resets Fri 6:59pm (America/New_York)")
        #expect(parsed.extraRateWindows.count == 1)
        #expect(parsed.extraRateWindows.first?.title == "Fable only")

        let fetcher = ClaudeUsageFetcher(
            browserDetection: BrowserDetection(cacheTTL: 0),
            environment: [:],
            dataSource: .cli)
        let fetchOverride: ClaudeStatusProbe.FetchOverride = { _, _, _ in parsed }
        let snapshot = try await ClaudeCLIResolver.withResolvedBinaryPathOverrideForTesting("/usr/bin/true") {
            try await ClaudeStatusProbe.withFetchOverrideForTesting(fetchOverride) {
                try await fetcher.loadLatestUsage(model: "sonnet")
            }
        }

        #expect(snapshot.primary.isSyntheticPlaceholder)
        #expect(snapshot.primary.usedPercent == 0)
        #expect(snapshot.primary.resetDescription == nil)
        #expect(snapshot.secondary?.usedPercent == 4)
        #expect(snapshot.secondary?.resetDescription == parsed.secondaryResetDescription)
    }

    @Test(arguments: ["Current session", "Curretsession", "Session"])
    func `empty session heading does not borrow the inline weekly percentage`(heading: String) throws {
        let parsed = try ClaudeStatusProbe.parse(text: """
        \(heading)
        Current week (all models) 69% used
        Resets Dec 13 at 9am (America/New_York)
        """)

        #expect(parsed.sessionPercentLeft == nil)
        #expect(parsed.primaryResetDescription == nil)
        #expect(parsed.weeklyPercentLeft == 31)
        #expect(parsed.secondaryResetDescription == "Resets Dec 13 at 9am (America/New_York)")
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
    func `AccountMenuLayoutPlanner prefers weekly for Claude weekly only snapshot`() {
        let weeklyOnly = ProviderAccountUsageSnapshot(
            id: ProviderAccountIdentity(source: "claude-native-profile", opaqueID: "jace"),
            provider: .claude,
            displayLabel: "Jace",
            isActive: false,
            snapshot: UsageSnapshot(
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
                updatedAt: Self.now),
            error: nil,
            sourceLabel: "claude")

        #expect(AccountMenuLayoutPlanner.headroomPercent(for: weeklyOnly) == 96)
    }
}
