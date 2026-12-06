import CodexBarCore
import Foundation
import SwiftUI
import Testing
@testable import CodexBar

struct JonesCompactAccountPresentationTests {
    private static let detailNow = Date(timeIntervalSince1970: 1_781_726_400)

    private static func detailAccount(
        weekly: RateWindow?,
        credits: [CodexRateLimitResetCredit] = [],
        error: String? = nil,
        hasSnapshot: Bool = true) -> ProviderAccountUsageSnapshot
    {
        ProviderAccountUsageSnapshot(
            id: ProviderAccountIdentity(source: "codex-account", opaqueID: "synthetic-details"),
            provider: .codex,
            displayLabel: "Friendly account",
            isActive: false,
            snapshot: hasSnapshot ? UsageSnapshot(
                primary: RateWindow(usedPercent: 10, windowMinutes: 300, resetsAt: nil, resetDescription: nil),
                secondary: weekly,
                codexResetCredits: CodexRateLimitResetCreditsSnapshot(
                    credits: credits,
                    availableCount: 99,
                    updatedAt: self.detailNow),
                updatedAt: self.detailNow) : nil,
            error: error,
            sourceLabel: "synthetic")
    }

    private static func resetCredit(
        id: String,
        expiresIn: TimeInterval?,
        status: CodexRateLimitResetCreditStatus = .available) -> CodexRateLimitResetCredit
    {
        CodexRateLimitResetCredit(
            id: id,
            resetType: "weekly",
            status: status,
            grantedAt: self.detailNow.addingTimeInterval(-86400),
            expiresAt: expiresIn.map { Self.detailNow.addingTimeInterval($0) },
            redeemStartedAt: nil,
            redeemedAt: nil,
            title: nil,
            description: nil)
    }

    @Test(arguments: [10.0, 95.0])
    func `healthy and constrained Codex rows show only weekly reset timing`(usedPercent: Double) throws {
        let weekly = RateWindow(
            usedPercent: usedPercent,
            windowMinutes: 10080,
            resetsAt: Self.detailNow.addingTimeInterval(399_600),
            resetDescription: nil)
        let account = Self.detailAccount(weekly: weekly)
        let detail = JonesCompactAccountPresentation.codexRowDetail(
            account: account,
            resetStyle: .countdown,
            now: Self.detailNow)
        let reset = try #require(UsageFormatter.resetLine(for: weekly, style: .countdown, now: Self.detailNow))

        #expect(detail.text == reset)
        #expect(detail.text?.contains("4d 15h") == true)
        #expect(detail.trailingDetail == nil)
    }

    @Test
    func `weekly absolute style leaves banked expiry as a countdown`() throws {
        let weekly = RateWindow(
            usedPercent: 25,
            windowMinutes: 10080,
            resetsAt: Self.detailNow.addingTimeInterval(399_600),
            resetDescription: nil)
        let account = Self.detailAccount(
            weekly: weekly,
            credits: [Self.resetCredit(id: "banked", expiresIn: 172_800)])
        let detail = JonesCompactAccountPresentation.codexRowDetail(
            account: account,
            resetStyle: .absolute,
            now: Self.detailNow)
        let reset = try #require(UsageFormatter.resetLine(for: weekly, style: .absolute, now: Self.detailNow))

        #expect(detail.text == reset)
        #expect(detail.trailingDetail?.text == "2d")
        #expect(detail.trailingDetail?.count == 1)
    }

    @Test
    func `banked expiry selects nearest available date and counts available inventory`() {
        let account = Self.detailAccount(
            weekly: nil,
            credits: [
                Self.resetCredit(id: "undated", expiresIn: nil),
                Self.resetCredit(id: "later", expiresIn: 259_200),
                Self.resetCredit(id: "redeemed", expiresIn: 60, status: .redeemed),
                Self.resetCredit(id: "expired", expiresIn: -1),
                Self.resetCredit(id: "at-now", expiresIn: 0),
                Self.resetCredit(id: "nearest", expiresIn: 86400),
            ])
        let detail = JonesCompactAccountPresentation.codexRowDetail(
            account: account,
            resetStyle: .countdown,
            now: Self.detailNow)

        #expect(detail.text == nil)
        #expect(detail.trailingDetail?.text == "1d")
        #expect(detail.trailingDetail?.count == 3)
        #expect(detail.trailingDetail?.accessibilityLabel == "Limit Reset Credits, 3 available, Expires in 1d")
    }

    @Test
    func `expired and undated inventory never invent a banked expiry`() {
        for credits in [
            [Self.resetCredit(id: "expired", expiresIn: -1)],
            [Self.resetCredit(id: "at-now", expiresIn: 0)],
            [Self.resetCredit(id: "undated", expiresIn: nil)],
            [],
        ] {
            let detail = JonesCompactAccountPresentation.codexRowDetail(
                account: Self.detailAccount(weekly: nil, credits: credits),
                resetStyle: .countdown,
                now: Self.detailNow)
            #expect(detail.trailingDetail == nil)
        }
    }

    @Test
    func `weekly missing date omits reset and missing usage or errors add no detail`() {
        let weekly = RateWindow(
            usedPercent: 20,
            windowMinutes: 10080,
            resetsAt: nil,
            resetDescription: "in 4d")
        let undated = JonesCompactAccountPresentation.codexRowDetail(
            account: Self.detailAccount(weekly: weekly),
            resetStyle: .countdown,
            now: Self.detailNow)
        #expect(undated.text == nil)
        for account in [
            Self.detailAccount(weekly: nil),
            Self.detailAccount(weekly: weekly, error: "Needs re-auth"),
            Self.detailAccount(weekly: weekly, hasSnapshot: false),
        ] {
            let detail = JonesCompactAccountPresentation.codexRowDetail(
                account: account,
                resetStyle: .countdown,
                now: Self.detailNow)
            #expect(detail.text == nil)
            #expect(detail.trailingDetail == nil)
        }
    }

    @Test
    @MainActor
    func `Claude reset detail places weekly left and session right without credit decoration`() throws {
        let session = RateWindow(
            usedPercent: 90,
            windowMinutes: 300,
            resetsAt: Self.detailNow.addingTimeInterval(3600),
            resetDescription: nil)
        let weekly = RateWindow(
            usedPercent: 40,
            windowMinutes: 10080,
            resetsAt: Self.detailNow.addingTimeInterval(86400),
            resetDescription: nil)
        let placeholder = RateWindow(
            usedPercent: 0,
            windowMinutes: 300,
            resetsAt: session.resetsAt,
            resetDescription: nil,
            isSyntheticPlaceholder: true)
        let undated = RateWindow(usedPercent: 99, windowMinutes: 300, resetsAt: nil, resetDescription: "tomorrow")
        let invalid = RateWindow(
            usedPercent: 0,
            windowMinutes: 300,
            resetsAt: Date(timeIntervalSinceReferenceDate: .infinity),
            resetDescription: nil)
        let windows: [RateWindow?] = [session, placeholder, undated, invalid, nil]
        let weeklyWindows: [RateWindow?] = [weekly, placeholder, undated, invalid, nil]
        for style in [ResetTimeDisplayStyle.countdown, .absolute] {
            let sessionText = try #require(UsageFormatter.resetLine(for: session, style: style, now: Self.detailNow))
            let weeklyText = try #require(UsageFormatter.resetLine(for: weekly, style: style, now: Self.detailNow))
            for primary in windows {
                for secondary in weeklyWindows {
                    let account = ProviderAccountUsageSnapshot(
                        id: .init(source: "claude-native-profile", opaqueID: "synthetic"),
                        provider: .claude,
                        displayLabel: "Synthetic",
                        isActive: false,
                        snapshot: UsageSnapshot(primary: primary, secondary: secondary, updatedAt: Self.detailNow),
                        error: nil,
                        sourceLabel: nil)
                    let detail = JonesCompactAccountPresentation.claudeRowDetail(
                        account: account,
                        resetStyle: style,
                        now: Self.detailNow)
                    #expect(detail.text == (secondary == weekly ? weeklyText : nil))
                    if primary == session {
                        let trailing = try #require(detail.trailingDetail)
                        let date = try #require(session.resetsAt)
                        let timing = style == .countdown
                            ? UsageFormatter.resetCountdownDescription(from: date, now: Self.detailNow)
                            : UsageFormatter.resetDescription(from: date, now: Self.detailNow)
                        #expect(trailing.text == "5h \(timing)")
                        #expect(trailing.accessibilityLabel == "Session, \(sessionText)")
                        #expect(trailing.count == nil)
                        #expect(trailing.expiryUrgency == nil)
                        #expect(trailing.foregroundColor(highlighted: false) == MenuHighlightStyle.normalSecondaryText)
                        #expect(trailing.foregroundColor(highlighted: true) == MenuHighlightStyle.selectionText)
                    } else {
                        #expect(detail.trailingDetail == nil)
                    }
                }
            }
        }
        for (snapshot, error) in [
            (nil, nil),
            (UsageSnapshot(
                primary: undated,
                secondary: nil,
                updatedAt: Self.detailNow), nil),
            (UsageSnapshot(
                primary: session,
                secondary: weekly,
                updatedAt: Self.detailNow), "Unavailable"),
        ] {
            let account = ProviderAccountUsageSnapshot(
                id: .init(source: "claude-native-profile", opaqueID: "synthetic"),
                provider: .claude,
                displayLabel: "Synthetic",
                isActive: false,
                snapshot: snapshot,
                error: error,
                sourceLabel: nil)
            let detail = JonesCompactAccountPresentation.claudeRowDetail(
                account: account,
                resetStyle: .countdown,
                now: Self.detailNow)
            #expect(detail.text == nil)
            #expect(detail.trailingDetail == nil)
        }
    }

    @Test
    func `compact summary preserves provider scope reset credits and missing data`() {
        let weekly = RateWindow(
            usedPercent: 20,
            windowMinutes: 10080,
            resetsAt: Self.detailNow.addingTimeInterval(86400),
            resetDescription: nil)
        let account = Self.detailAccount(weekly: weekly, credits: [Self.resetCredit(id: "banked", expiresIn: 172_800)])
        for provider in [UsageProvider.codex, .claude] {
            let row = JonesCompactAccountPresentation.overviewSummaryRow(
                .init(
                    provider: provider,
                    label: provider.rawValue,
                    snapshot: account.snapshot,
                    hasError: false,
                    isRefreshing: false),
                resetStyle: .absolute,
                now: Self.detailNow)
            #expect(row.label == provider.rawValue)
            #expect(row.constraintDetail == UsageFormatter.resetLine(
                for: weekly,
                style: .absolute,
                now: Self.detailNow))
            #expect(row.trailingDetail?.count == (provider == .codex ? 1 : nil))
            #expect(!row.showsBestBadge)
            #expect(!row.isActiveAccount)
            let empty = JonesCompactAccountPresentation.overviewSummaryRow(
                .init(
                    provider: provider,
                    label: provider.rawValue,
                    snapshot: nil,
                    hasError: false,
                    isRefreshing: true),
                resetStyle: .countdown,
                now: Self.detailNow)
            #expect(empty.constraintDetail == nil)
            #expect(empty.headroomPercent == nil)
            #expect(empty.trailingDetail == nil)
            #expect(empty.isRefreshing)
        }
        #expect(JonesCompactAccountPresentation.claudeRowDetail(
            account: account,
            resetStyle: .countdown,
            now: Self.detailNow).text == nil)
    }

    private func accounts(
        count: Int = 5,
        activeIndex: Int = 0,
        provider: UsageProvider = .codex,
        source: String = "codex-account",
        usedPercent: Double? = nil,
        error: String? = nil,
        hasSnapshot: Bool = true) -> [ProviderAccountUsageSnapshot]
    {
        (0..<count).map { index in
            ProviderAccountUsageSnapshot(
                id: ProviderAccountIdentity(source: source, opaqueID: "synthetic-\(index)"),
                provider: provider,
                displayLabel: "account\(index)@example.com",
                isActive: index == activeIndex,
                canActivate: index != activeIndex,
                snapshot: hasSnapshot ? UsageSnapshot(
                    primary: RateWindow(
                        usedPercent: usedPercent ?? Double(min(index * 5, 45)),
                        windowMinutes: nil,
                        resetsAt: nil,
                        resetDescription: nil),
                    secondary: nil,
                    updatedAt: Date(timeIntervalSince1970: 1_782_000_000)) : nil,
                error: error,
                sourceLabel: "synthetic")
        }
    }

    private func accountIDs(in plan: AccountMenuLayoutPlanner.Plan) -> [ProviderAccountIdentity] {
        plan.rows.compactMap { row in
            switch row {
            case let .card(id): id
            case let .compact(compact): compact.accountID
            case .collapsedHealthy: nil
            }
        }
    }

    private func activeCompactIDs(in plan: AccountMenuLayoutPlanner.Plan) -> [ProviderAccountIdentity] {
        plan.rows.compactMap { row in
            if case let .compact(compact) = row, compact.isActive { return compact.accountID }
            return nil
        }
    }

    @Test(arguments: [0, 1, 2, 3, 4, 5, 6, 8, 9, 12])
    func `Codex initially shows every account collapsed without a healthy tail fold`(count: Int) {
        let accounts = self.accounts(count: count)
        let codex = JonesCompactAccountPresentation.plan(for: .codex, accounts: accounts)
        #expect(codex.usesCompactLayout == (count > 0))
        #expect(self.accountIDs(in: codex).count == count)
        if count == 0 {
            #expect(codex.rows.isEmpty)
            return
        }
        #expect(!codex.rows.contains { if case .card = $0 { true } else { false } })
        #expect(self.activeCompactIDs(in: codex) == [accounts[0].id])
        #expect(codex.rows.count == count)
        #expect(!codex.rows.contains { if case .collapsedHealthy = $0 { true } else { false } })
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 8, 12])
    func `other providers retain default planning at every account count`(count: Int) {
        let accounts = self.accounts(count: count, provider: .claude)
        for tailExpanded in [false, true] {
            let unchanged = JonesCompactAccountPresentation.plan(
                for: .claude,
                accounts: accounts,
                expandedAccountIDs: [accounts[count - 1].id],
                collapsedAccountIDs: [accounts[0].id],
                healthyTailExpanded: tailExpanded)
            #expect(unchanged == AccountMenuLayoutPlanner.plan(
                accounts: accounts,
                expandedAccountIDs: [accounts[count - 1].id],
                healthyTailExpanded: tailExpanded,
                collapsedAccountIDs: [accounts[0].id]))
        }
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 8, 12])
    func `every visible account toggles compact and full without changing account order`(count: Int) {
        let accounts = self.accounts(count: count)
        var expandedIDs: Set<ProviderAccountIdentity> = []
        var collapsedIDs: Set<ProviderAccountIdentity> = []
        let initial = JonesCompactAccountPresentation.plan(for: .codex, accounts: accounts)
        for accountID in self.accountIDs(in: initial) {
            for expanded in [false, true, false, true] {
                JonesCompactAccountPresentation.setExpanded(
                    expanded,
                    accountID: accountID,
                    expandedAccountIDs: &expandedIDs,
                    collapsedAccountIDs: &collapsedIDs)
                let plan = JonesCompactAccountPresentation.plan(
                    for: .codex,
                    accounts: accounts,
                    expandedAccountIDs: expandedIDs,
                    collapsedAccountIDs: collapsedIDs)
                #expect(self.accountIDs(in: plan) == self.accountIDs(in: initial))
                #expect(plan.rows.contains(.card(accountID)) == expanded)
                #expect(plan.rows.contains { row in
                    if case let .compact(compact) = row { return compact.accountID == accountID }
                    return false
                } == !expanded)
                #expect(expandedIDs.isDisjoint(with: collapsedIDs))
            }
        }
    }

    @Test
    func `collapse stays with account identity when active selection changes`() {
        let original = self.accounts()
        var expandedIDs: Set<ProviderAccountIdentity> = []
        var collapsedIDs: Set<ProviderAccountIdentity> = []
        JonesCompactAccountPresentation.setExpanded(
            false,
            accountID: original[0].id,
            expandedAccountIDs: &expandedIDs,
            collapsedAccountIDs: &collapsedIDs)
        let switched = self.accounts(activeIndex: 2)
        let plan = JonesCompactAccountPresentation.plan(
            for: .codex,
            accounts: switched,
            expandedAccountIDs: expandedIDs,
            collapsedAccountIDs: collapsedIDs)
        #expect(!plan.rows.contains { if case .card = $0 { true } else { false } })
        #expect(self.activeCompactIDs(in: plan) == [switched[2].id])
        #expect(self.accountIDs(in: plan) == switched.map(\.id))

        let removed = Array(switched.dropFirst())
        let afterRemoval = JonesCompactAccountPresentation.plan(
            for: .codex,
            accounts: removed,
            expandedAccountIDs: expandedIDs,
            collapsedAccountIDs: collapsedIDs)
        #expect(!self.accountIDs(in: afterRemoval).contains(original[0].id))
        #expect(self.accountIDs(in: afterRemoval) == removed.map(\.id))
        #expect(self.activeCompactIDs(in: afterRemoval) == [switched[2].id])
    }

    @Test(arguments: [6, 8, 9, 12])
    func `Codex healthy tail expansion does not change the complete account list`(count: Int) {
        let accounts = self.accounts(count: count)
        let initial = JonesCompactAccountPresentation.plan(for: .codex, accounts: accounts)
        #expect(self.accountIDs(in: initial).count == count)
        let revealed = JonesCompactAccountPresentation.plan(
            for: .codex,
            accounts: accounts,
            healthyTailExpanded: true)
        #expect(Set(self.accountIDs(in: revealed)) == Set(accounts.map(\.id)))
        #expect(revealed.rows.count == count)
        let visibleIDs = Set(self.accountIDs(in: initial))
        #expect(self.accountIDs(in: revealed).filter { visibleIDs.contains($0) } == self.accountIDs(in: initial))
        var expandedIDs: Set<ProviderAccountIdentity> = []
        var collapsedIDs: Set<ProviderAccountIdentity> = []
        for account in accounts {
            for expanded in [true, false] {
                JonesCompactAccountPresentation.setExpanded(
                    expanded,
                    accountID: account.id,
                    expandedAccountIDs: &expandedIDs,
                    collapsedAccountIDs: &collapsedIDs)
                let toggled = JonesCompactAccountPresentation.plan(
                    for: .codex,
                    accounts: accounts,
                    expandedAccountIDs: expandedIDs,
                    collapsedAccountIDs: collapsedIDs,
                    healthyTailExpanded: true)
                #expect(self.accountIDs(in: toggled) == self.accountIDs(in: revealed))
                #expect(toggled.rows.contains(.card(account.id)) == expanded)
            }
        }
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 8, 12])
    func `last menu close resets overrides and requests a rebuild before reopening`(count: Int) {
        let accounts = self.accounts(count: count)
        let expandedID = accounts[count - 1].id
        var expandedIDs: Set<ProviderAccountIdentity> = count > 1 ? [expandedID] : []
        var collapsedIDs: Set<ProviderAccountIdentity> = [accounts[0].id]
        var expandedProviders: Set<ProviderInstanceID> = [.codex]
        #expect(!JonesCompactAccountPresentation.resetIfIdle(
            hasOpenMenus: true,
            expandedAccountIDs: &expandedIDs,
            collapsedAccountIDs: &collapsedIDs,
            expandedHealthyTailProviders: &expandedProviders))
        #expect(expandedIDs == (count > 1 ? [expandedID] : []))
        #expect(collapsedIDs == [accounts[0].id])
        #expect(expandedProviders == [.codex])

        #expect(JonesCompactAccountPresentation.resetIfIdle(
            hasOpenMenus: false,
            expandedAccountIDs: &expandedIDs,
            collapsedAccountIDs: &collapsedIDs,
            expandedHealthyTailProviders: &expandedProviders))
        #expect(expandedIDs.isEmpty && collapsedIDs.isEmpty && expandedProviders.isEmpty)
        let reopened = JonesCompactAccountPresentation.plan(
            for: .codex,
            accounts: accounts,
            expandedAccountIDs: expandedIDs,
            collapsedAccountIDs: collapsedIDs,
            healthyTailExpanded: expandedProviders.contains(.codex))
        #expect(reopened == JonesCompactAccountPresentation.plan(for: .codex, accounts: accounts))
        #expect(!reopened.rows.contains { if case .card = $0 { true } else { false } })
        #expect(self.accountIDs(in: reopened) == accounts.map(\.id))
        #expect(!JonesCompactAccountPresentation.resetIfIdle(
            hasOpenMenus: false,
            expandedAccountIDs: &expandedIDs,
            collapsedAccountIDs: &collapsedIDs,
            expandedHealthyTailProviders: &expandedProviders))
    }

    @Test(arguments: [0, 2, 4])
    func `Codex keeps the caller's account order regardless of active account or headroom`(activeIndex: Int) {
        // Synthetic usage rises with index, so headroom sorting would reverse this order.
        let accounts = self.accounts(count: 5, activeIndex: activeIndex)
        let plan = JonesCompactAccountPresentation.plan(for: .codex, accounts: accounts)
        #expect(self.accountIDs(in: plan) == accounts.map(\.id))
        #expect(self.activeCompactIDs(in: plan) == [accounts[activeIndex].id])

        let expanded = JonesCompactAccountPresentation.plan(
            for: .codex,
            accounts: accounts,
            expandedAccountIDs: [accounts[activeIndex].id])
        #expect(self.accountIDs(in: expanded) == accounts.map(\.id))
        #expect(expanded.rows[activeIndex] == .card(accounts[activeIndex].id))
    }

    @Test
    func `Overview keeps Codex order and leaves the active account to the provider summary row`() {
        let accounts = self.accounts(count: 5, activeIndex: 2)
        let plan = AccountMenuLayoutPlanner.plan(
            accounts: accounts,
            healthyTailExpanded: true,
            policy: JonesCompactAccountPresentation.overviewPolicy(includeActiveAccount: false))
        #expect(self.accountIDs(in: plan) == accounts.map(\.id))
        #expect(plan.rows[2] == .card(accounts[2].id))
    }

    @Test
    func `Claude menu expands the active profile in place and overview keeps every profile in order`() {
        let accounts = self.accounts(count: 4, activeIndex: 2, provider: .claude, source: "claude-native-profile")
        let menu = JonesCompactAccountPresentation.plan(for: .claude, accounts: accounts)
        #expect(self.accountIDs(in: menu) == accounts.map(\.id))
        #expect(menu.rows[2] == .card(accounts[2].id))
        let collapsed = JonesCompactAccountPresentation.plan(
            for: .claude, accounts: accounts, collapsedAccountIDs: [accounts[2].id])
        #expect(self.accountIDs(in: collapsed) == accounts.map(\.id))
        #expect(self.activeCompactIDs(in: collapsed) == [accounts[2].id])
        let overview = AccountMenuLayoutPlanner.plan(
            accounts: accounts,
            policy: JonesCompactAccountPresentation.overviewPolicy(includeActiveAccount: true))
        #expect(self.accountIDs(in: overview) == accounts.map(\.id))
        #expect(self.activeCompactIDs(in: overview) == [accounts[2].id])
    }

    @Test
    func `Codex never hides constrained error or unknown usage rows`() {
        let fixtures = [
            self.accounts(count: 8, usedPercent: 60),
            self.accounts(count: 8, usedPercent: 95),
            self.accounts(count: 8, error: "Synthetic unavailable account"),
            self.accounts(count: 8, hasSnapshot: false),
        ]
        for accounts in fixtures {
            let plan = JonesCompactAccountPresentation.plan(for: .codex, accounts: accounts)
            #expect(Set(self.accountIDs(in: plan)) == Set(accounts.map(\.id)))
            #expect(plan.rows.count == accounts.count)
        }
    }
}

extension JonesCompactAccountPresentationTests {
    @Test
    func `low quota reset detail stays neutral while percentage severity and errors survive`() {
        let snapshot = Self.detailAccount(weekly: RateWindow(
            usedPercent: 96,
            windowMinutes: 10080,
            resetsAt: Self.detailNow.addingTimeInterval(399_600),
            resetDescription: nil)).snapshot
        let healthy = JonesCompactAccountPresentation.overviewSummaryRow(
            .init(
                provider: .codex,
                label: "Synthetic account",
                snapshot: snapshot,
                hasError: false,
                isRefreshing: false),
            resetStyle: .countdown,
            now: Self.detailNow)
        #expect(healthy.severity == .critical)
        #expect(healthy.headroomLabel == "4%")
        #expect(healthy.detailIsResetTiming)
        #expect(!healthy.detailIsError)
        let unavailable = JonesCompactAccountPresentation.overviewSummaryRow(
            .init(
                provider: .codex,
                label: "Synthetic account",
                snapshot: snapshot,
                hasError: true,
                isRefreshing: false),
            resetStyle: .countdown,
            now: Self.detailNow)
        #expect(unavailable.detailIsError)
        #expect(!unavailable.detailIsResetTiming)
        var quota = healthy
        quota.detailIsResetTiming = false
        #expect(quota.detailIsError)
        #expect(quota.heightFingerprint != healthy.heightFingerprint)
    }
}

extension JonesCompactAccountPresentationTests {
    @Test(arguments: [1.0, 86400.0, 86401.0, 172_800.0])
    @MainActor
    func `banked expiry urgency colors the trailing detail and preserves selection contrast`(
        remainingSeconds: TimeInterval) throws
    {
        let account = Self.detailAccount(
            weekly: nil,
            credits: [
                Self.resetCredit(id: "later", expiresIn: remainingSeconds + 86400),
                Self.resetCredit(id: "redeemed", expiresIn: 1, status: .redeemed),
                Self.resetCredit(id: "expired", expiresIn: 0),
                Self.resetCredit(id: "nearest", expiresIn: remainingSeconds),
                Self.resetCredit(id: "undated", expiresIn: nil),
            ])
        let detail = JonesCompactAccountPresentation.codexRowDetail(
            account: account,
            resetStyle: .countdown,
            now: Self.detailNow)
        let trailing = try #require(detail.trailingDetail)
        let isUrgent = remainingSeconds <= 86400
        #expect(trailing.expiryUrgency == (isUrgent ? .urgent : .upcoming))
        let expectedColor = Color(nsColor: isUrgent ? .systemRed : .systemOrange)
        #expect(trailing.foregroundColor(highlighted: false) == expectedColor)
        #expect(trailing.foregroundColor(highlighted: true) == MenuHighlightStyle.selectionText)
        #expect(trailing.count == 3)
        #expect(detail.text == nil)
    }

    @Test
    func `expired nearest credit yields the next available credit urgency`() throws {
        let account = Self.detailAccount(
            weekly: nil,
            credits: [
                Self.resetCredit(id: "soon", expiresIn: 60),
                Self.resetCredit(id: "later", expiresIn: 3 * 86400),
            ])
        let before = JonesCompactAccountPresentation.codexRowDetail(
            account: account,
            resetStyle: .countdown,
            now: Self.detailNow)
        let after = JonesCompactAccountPresentation.codexRowDetail(
            account: account,
            resetStyle: .countdown,
            now: Self.detailNow.addingTimeInterval(60))
        let beforeTrailing = try #require(before.trailingDetail)
        let afterTrailing = try #require(after.trailingDetail)
        #expect(beforeTrailing.expiryUrgency == .urgent)
        #expect(afterTrailing.expiryUrgency == .upcoming)
        #expect(after.trailingDetail?.count == 1)
    }

    @Test
    @MainActor
    func `trailing urgency participates in row identity without changing left detail severity`() {
        let trailing = MenuCardCompactAccountRowView.TrailingDetail(
            text: "1d",
            count: 3,
            accessibilityLabel: "Synthetic expiry",
            expiryUrgency: .upcoming)
        var row = MenuCardCompactAccountRowView.Model(
            label: "Synthetic account",
            headroomPercent: 4,
            severity: .critical,
            constraintDetail: "Resets in 4d 15h",
            hasError: false,
            showsBestBadge: false,
            trailingDetail: trailing,
            detailIsResetTiming: true)
        let original = row
        row.trailingDetail?.expiryUrgency = .urgent
        #expect(row != original)
        #expect(row.heightFingerprint != original.heightFingerprint)
        #expect(!row.detailIsError)
        #expect(row.severity == .critical)
        #expect(row.headroomLabel == "4%")
        var neutral = trailing
        neutral.expiryUrgency = nil
        #expect(neutral.foregroundColor(highlighted: false) == MenuHighlightStyle.normalSecondaryText)
    }
}
