import Foundation
import Testing
@testable import CodexBarCore

/// Newest-panel selection, replayed captures and credits-only panels in Jones's typed Claude CLI parser. Adapted
/// from upstream steipete/CodexBar 3cc742d42 (#5278) and 53d46c836 (#3854); real-capture goldens live in
/// `Fixtures/ProviderPayloads/claude`.
struct ClaudeCLIUsagePanelTests {
    private static let header = "Settings:  Status   Config   Usage"
    private static let quota = "\(header)\nCurrent session\n10% used\nCurrent week (all models)\n20% used\n"
    private static let status = "\(header)\nLogin method: Claude Max Account\nAccount: user@example.com\n"

    // MARK: - Newest panel selection

    @Test
    func `trailing status screen keeps the newest usage panel authoritative`() throws {
        let snap = try ClaudeStatusProbe.parse(text: Self.quota + Self.status)
        #expect(snap.sessionPercentLeft == 90)
        #expect(snap.weeklyPercentLeft == 80)
        #expect(snap.accountEmail == "user@example.com")
    }

    @Test
    func `reused session picks the newest usage panel over an older one before a trailing status`() throws {
        let older = "\(Self.header)\nCurrent session\n70% used\nCurrent week (all models)\n60% used\n"
        let snap = try ClaudeStatusProbe.parse(text: older + Self.quota + Self.status)
        #expect(snap.sessionPercentLeft == 90)
        #expect(snap.weeklyPercentLeft == 80)
    }

    @Test
    func `garbled newest panel is still chosen over stale rows`() throws {
        let garbled = "\(Self.header)\nCurretsession\n30% used"
        let snap = try ClaudeStatusProbe.parse(text: Self.quota + garbled + "\n" + Self.status)
        #expect(snap.sessionPercentLeft == 70)
        #expect(snap.weeklyPercentLeft == nil)
    }

    @Test(arguments: ["Loading usage data", "No usage data"])
    func `older quota frame cannot stand in for a newer loading or empty panel`(newer: String) {
        #expect(throws: ClaudeStatusProbeError.self) {
            try ClaudeStatusProbe.parse(text: Self.quota + "\(Self.header)\n\(newer)\n" + Self.status)
        }
    }

    @Test
    func `weekly only newest panel completes without inventing a session quota`() throws {
        let loading = "\(Self.header)\nCurrent week (all models)\nLoading usage data…\nEsc to cancel\n"
        let weekly = "\(Self.header)\nCurrent week (all models)\n███ 55% used\n"
            + "Resets Sep 23 at 3pm (Europe/Stockholm)\nCurrent week (Fable only)\n█ 14% used\n"
        let snap = try ClaudeStatusProbe.parse(text: loading + weekly + Self.status)
        #expect(snap.sessionPercentLeft == nil)
        #expect(snap.weeklyPercentLeft == 45)
        #expect(snap.secondaryResetDescription == "Resets Sep 23 at 3pm (Europe/Stockholm)")
        #expect(snap.extraRateWindows.map(\.id) == ["claude-weekly-scoped-fable-only"])
    }

    @Test
    func `status context meter alone does not become a usage panel`() throws {
        let statusWithMeter = "\(Self.header)\nModel: Default | Opus 4.1 · 12% used\nAccount: user@example.com\n"
        let snap = try ClaudeStatusProbe.parse(text: Self.quota + statusWithMeter)
        #expect(snap.sessionPercentLeft == 90)
    }

    @Test
    func `usage insight rows never become a plan name`() throws {
        let text = """
        \(Self.header)
        Current week (all models)
        ███ 46% used
        What's contributing to your usage?
        MCP servers % of usage
        Claude Browser 3%
        Claude Code iOS Simulator 6%
        Usage credits
        Usage credits are off · /usage-credits to turn them on
        """
        let snap = try ClaudeStatusProbe.parse(text: text)
        #expect(snap.weeklyPercentLeft == 54)
        #expect(snap.loginMethod == nil)
        let withPlan = try ClaudeStatusProbe.parse(text: "Claude Max Account\n" + text)
        #expect(withPlan.loginMethod == "Max")
    }

    // MARK: - Replay

    @Test
    func `identity uses the final status frame with cursor positioned spaces`() throws {
        let status = "\u{1b}[2J\u{1b}[HEmail: old@example.com\nOrg: OldData Previous\nLogin method: Claude Pro Account"
            + "\u{1b}[HEmail:\u{1b}[8Gfixture@example.com\u{1b}[K\u{1b}[2;1HOrg:\u{1b}[6GExample\u{1b}[14GOrg\u{1b}[K"
            + "\u{1b}[3;1HLogin\u{1b}[7Gmethod:\u{1b}[15GClaude\u{1b}[22GMax\u{1b}[26GAccount\u{1b}[K"
        let identity = ClaudeStatusProbe.parseIdentity(usageText: nil, statusText: status)
        #expect(identity.accountEmail == "fixture@example.com")
        #expect(identity.accountOrganization == "Example Org")
        #expect(identity.loginMethod == "Max")
        let usage = "Current session\n3% used"
        let snapshot = try ClaudeStatusProbe.parse(text: usage, statusText: status)
        #expect(snapshot.accountEmail == identity.accountEmail)
        #expect(snapshot.loginMethod == identity.loginMethod)
        #expect(snapshot.rawText == usage + status)
    }

    @Test
    func `styled plain reports preserve CR delimiters and ignore OSC contents`() throws {
        let title = "\u{1b}]0;\u{1b}[HCurrent session 99% used\u{7}"
        let text = title + "\u{1b}[35mCurrent session\u{1b}[0m\r3% used\r"
        let snapshot = try ClaudeStatusProbe.parse(text: text)
        #expect(snapshot.sessionPercentLeft == 97)
    }

    @Test
    func `styled plain reports are not clipped or wrapped to PTY geometry`() throws {
        let padding = String(repeating: "report detail\n", count: ClaudeCLIScreen.rows + 5)
        let organization = String(repeating: "Example", count: 30)
        let text = "\u{1b}[32mCurrent session\n3% used\n" + padding
            + "Org: \(organization)\nEmail: fixture@example.com\u{1b}[0m"
        let snapshot = try ClaudeStatusProbe.parse(text: text)
        #expect(snapshot.sessionPercentLeft == 97)
        #expect(snapshot.accountOrganization == organization)
        #expect(snapshot.accountEmail == "fixture@example.com")
    }

    @Test
    func `erase sequences alone keep a CR delimited plain report readable`() throws {
        let text = " Settings:  Status   Config   Usage\r Current session\u{1b}[K\r ███  28% remaining\r"
            + " Current week (all models)\r ██\u{1b}[K█  27% remaining\r Esc t\u{1b}[Ko cancel"
        let snap = try ClaudeStatusProbe.parse(text: text)
        #expect(snap.sessionPercentLeft == 28)
        #expect(snap.weeklyPercentLeft == 27)
    }

    @Test
    func `redrawn percentage replaces the stale cells instead of gluing them`() throws {
        // Without replay, stripping CSI leaves "46%used" followed by the redraw fragment "7".
        let text = "\u{1b}[HCurrent week (all models)\r\n████ 46% used\r\n"
            + "Resets Dec 2 at 2pm (Europe/Stockholm)"
            + "\u{1b}[2;7H7\u{1b}[3;17H1:59pm (Europe/Stockholm)\u{1b}[K"
        let snap = try ClaudeStatusProbe.parse(text: text)
        #expect(snap.weeklyPercentLeft == 53)
        #expect(snap.secondaryResetDescription == "Resets Dec 2 at 1:59pm (Europe/Stockholm)")
    }

    // MARK: - Credits-only panels

    private static let creditsOnly = """
    Settings Status Config Usage Stats
    What's contributing to your usage?
    Approximate · sessions on this computer only
    Last 24h · shares overlap
    80% Start fresh when you switch tasks
    Usage credits
    █████ 57% used
    $57.00 / $100.00 spent · Resets Dec 1 (Asia/Calcutta)
    Session
    Estimated cost: $0.0000
    """

    @Test
    func `credits only usage is a valid panel without invented session quotas`() throws {
        let snap = try ClaudeStatusProbe.parse(
            text: Self.creditsOnly,
            statusText: "\nSettings Status Config Usage Stats\nAccount: synthetic@example.invalid\n")
        #expect(snap.sessionPercentLeft == nil)
        #expect(snap.weeklyPercentLeft == nil)
        #expect(snap.extraRateWindows.isEmpty)
        #expect(snap.providerCost?.used == 57)
        #expect(snap.providerCost?.limit == 100)
        #expect(snap.accountEmail == "synthetic@example.invalid")

        let usage = try ClaudeUsageFetcher.makeSnapshot(from: snap)
        #expect(usage.primaryWindowKind == .spendLimit)
        #expect(usage.secondary == nil)
        #expect(usage.opus == nil)
        #expect(usage.extraRateWindows.isEmpty)
        #expect(usage.providerCost?.used == 57)
        #expect(abs(usage.primary.usedPercent - 57) < 0.0001)
        #expect(!usage.primary.isSyntheticPlaceholder)
    }

    @Test
    func `credits capture completes only once the spend amounts render`() {
        let normalized = Self.creditsOnly.lowercased().filter { !$0.isWhitespace }
        #expect(ClaudeStatusProbe.usageCaptureHasCreditsValue(normalized))
        #expect(!ClaudeStatusProbe.usageCaptureHasCreditsValue("usagecreditsloadingusagedata"))
        let palette = "/usage-creditsconfigureusagecreditsorrequestthem…currentweek(allmodels)46%used"
        #expect(!ClaudeStatusProbe.usageCaptureHasCreditsValue(palette))
    }

    @Test
    func `incomplete or loading credits blocks still fail`() {
        #expect(throws: ClaudeStatusProbeError.self) {
            try ClaudeStatusProbe.parse(text: "Usage credits\nLoading usage data")
        }
        #expect(throws: ClaudeStatusProbeError.self) {
            try ClaudeStatusProbe.parse(text: "\(Self.header)\nUsage credits\n57% used\n")
        }
    }

    @Test
    func `earlier credits cannot validate a newer loading or empty panel`() throws {
        let earlier = "Usage credits\n$25 / $100 spent\n"
        for panel in ["Loading usage data", "No usage data"] {
            #expect(throws: ClaudeStatusProbeError.self) {
                try ClaudeStatusProbe.parse(text: earlier + "Settings Status Config Usage Stats\n" + panel)
            }
        }
        let quota = try ClaudeStatusProbe.parse(
            text: earlier + "Settings Status Config Usage Stats\nCurrent session\n12% used")
        #expect(quota.providerCost == nil)
        #expect(quota.sessionPercentLeft == 88)
    }

    @Test
    func `quota snapshots keep the existing CLI shape when credits render beside them`() throws {
        let text = Self.quota + "Usage credits\n0% used\n$0 / $10 spent · Resets Dec 1 (Europe/Stockholm)\n"
        let usage = try ClaudeUsageFetcher.makeSnapshot(from: ClaudeStatusProbe.parse(text: text))
        #expect(usage.primaryWindowKind == .usage)
        #expect(usage.primary.usedPercent == 10)
        #expect(usage.secondary?.usedPercent == 20)
        // The credits block's own reset is not the weekly quota's reset.
        #expect(usage.secondary?.resetDescription == nil)
        #expect(usage.providerCost == nil)
    }
}
