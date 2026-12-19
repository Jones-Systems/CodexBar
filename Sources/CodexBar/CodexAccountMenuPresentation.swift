import CodexBarCore
import Foundation

enum CodexAccountHealth: Equatable {
    case ok
    case needsReauth
    case workspaceDeactivated
    case missingAuth
    case unavailable

    var label: String? {
        switch self {
        case .ok:
            nil
        case .needsReauth:
            "Needs re-auth"
        case .workspaceDeactivated:
            "Workspace deactivated"
        case .missingAuth:
            "Missing auth"
        case .unavailable:
            "Unavailable"
        }
    }

    static func status(for account: CodexVisibleAccount, error: String?) -> CodexAccountHealth {
        if let error {
            return self.status(forError: error)
        }
        if account.authenticationHealthLabel != nil {
            return .missingAuth
        }
        return .ok
    }

    static func status(forError error: String) -> CodexAccountHealth {
        let normalized = error.lowercased()
        if normalized.contains("deactivated") {
            return .workspaceDeactivated
        }
        // HTTP 403 is a permission refusal for the selected workspace, not an expired sign-in,
        // even when the server's body mentions authorization.
        if normalized.contains("permission denied (http 403)") {
            return .unavailable
        }
        if normalized.contains("expired") ||
            normalized.contains("revoked") ||
            normalized.contains("unauthorized") ||
            normalized.contains("401")
        {
            return .needsReauth
        }
        if normalized.contains("missing"), normalized.contains("auth") {
            return .missingAuth
        }
        return .unavailable
    }
}

enum CodexAccountPresentationOrdering {
    static func orderedAccounts(
        _ accounts: [CodexVisibleAccount],
        snapshots: [CodexAccountUsageSnapshot],
        activeVisibleAccountID: String?)
        -> [CodexVisibleAccount]
    {
        guard accounts.count > 1, !accounts.contains(where: { $0.jonesCodeProfile != nil }) else { return accounts }
        let snapshotByID = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
        let rankedAccounts = accounts.enumerated().map { index, account in
            RankedAccount(
                account: account,
                rank: Rank(
                    account: account,
                    snapshot: snapshotByID[account.id],
                    activeVisibleAccountID: activeVisibleAccountID,
                    originalIndex: index))
        }
        let grouped = Dictionary(grouping: rankedAccounts, by: { Self.workspaceSortKey(for: $0.account) })
        return grouped.values.sorted { lhs, rhs in
            (lhs.map(\.rank).min() ?? .last) < (rhs.map(\.rank).min() ?? .last)
        }.flatMap { group in
            group.sorted { lhs, rhs in lhs.rank < rhs.rank }.map(\.account)
        }
    }

    private struct RankedAccount {
        let account: CodexVisibleAccount
        let rank: Rank
    }

    private struct Rank: Comparable {
        static let last = Rank(bucket: Int.max, availabilityScore: -.greatestFiniteMagnitude, originalIndex: Int.max)

        let bucket: Int
        let availabilityScore: Double
        let displaySort: String
        let originalIndex: Int

        private init(bucket: Int, availabilityScore: Double, originalIndex: Int) {
            self.bucket = bucket
            self.availabilityScore = availabilityScore
            self.displaySort = ""
            self.originalIndex = originalIndex
        }

        init(
            account: CodexVisibleAccount,
            snapshot: CodexAccountUsageSnapshot?,
            activeVisibleAccountID: String?,
            originalIndex: Int)
        {
            self.originalIndex = originalIndex
            self.displaySort = account.menuDisplayName.lowercased()

            if account.id == activeVisibleAccountID {
                self.bucket = 0
            } else {
                let health = CodexAccountHealth.status(for: account, error: snapshot?.error)
                if health != .ok {
                    self.bucket = health == .missingAuth ? 4 : 3
                } else if let availability = Self.availability(snapshot?.snapshot), availability <= 0 {
                    self.bucket = 2
                } else {
                    self.bucket = 1
                }
            }
            self.availabilityScore = Self.availability(snapshot?.snapshot) ?? -1
        }

        static func < (lhs: Rank, rhs: Rank) -> Bool {
            if lhs.bucket != rhs.bucket { return lhs.bucket < rhs.bucket }
            if lhs.availabilityScore != rhs.availabilityScore {
                return lhs.availabilityScore > rhs.availabilityScore
            }
            if lhs.displaySort != rhs.displaySort { return lhs.displaySort < rhs.displaySort }
            return lhs.originalIndex < rhs.originalIndex
        }

        private static func availability(_ snapshot: UsageSnapshot?) -> Double? {
            guard let snapshot else { return nil }
            let session = snapshot.primary?.remainingPercent
            let weekly = snapshot.secondary?.remainingPercent
            return switch (session, weekly) {
            case let (.some(session), .some(weekly)):
                min(session, weekly)
            case let (.some(session), .none):
                session
            case let (.none, .some(weekly)):
                weekly
            case (.none, .none):
                nil
            }
        }
    }

    private static func workspaceSortKey(for account: CodexVisibleAccount) -> String {
        if let workspaceAccountID = account.workspaceAccountID, !workspaceAccountID.isEmpty {
            return workspaceAccountID.lowercased()
        }
        return account.menuWorkspaceLabel?.lowercased() ?? "personal"
    }
}

struct CodexAccountWorkspaceSection: Equatable {
    let title: String
    let accounts: [CodexVisibleAccount]
}

extension [CodexVisibleAccount] {
    func codexWorkspaceSections() -> [CodexAccountWorkspaceSection] {
        guard !self.isEmpty else { return [] }
        var sections: [CodexAccountWorkspaceSection] = []
        for account in self {
            let title = account.menuWorkspaceLabel ?? "Personal"
            if let index = sections.indices.last, sections[index].title == title {
                var accounts = sections[index].accounts
                accounts.append(account)
                sections[index] = CodexAccountWorkspaceSection(title: title, accounts: accounts)
            } else {
                sections.append(CodexAccountWorkspaceSection(title: title, accounts: [account]))
            }
        }
        return sections
    }
}

extension CodexVisibleAccountProjection {
    var orderedEnrolledMenuPaths: [String] {
        let normalizedPaths = self.fleetProfileHomePaths.compactMap { CodexHomeScope.normalizedHomePath($0) }
        var seen: Set<String> = []
        let uniquePaths = normalizedPaths.filter { seen.insert($0).inserted }
        let byAlias = Dictionary(grouping: uniquePaths, by: { URL(fileURLWithPath: $0).lastPathComponent })
        return uniquePaths.filter { path in
            let alias = URL(fileURLWithPath: path).lastPathComponent
            return alias != "default" && byAlias[alias]?.count == 1
        }
    }

    var enrolledMenuPaths: Set<String> {
        Set(self.orderedEnrolledMenuPaths)
    }

    var hasNamedFleetRoster: Bool {
        !self.enrolledMenuPaths.isEmpty
    }

    private var jonesCodeLiveAccountMatch: (live: CodexVisibleAccount, named: CodexVisibleAccount)? {
        guard self.hasJonesCodeConfiguration,
              let live = self.visibleAccounts.first(where: {
                  $0.id == self.liveVisibleAccountID && $0.selectionSource == .liveSystem
              }) else { return nil }
        let matches = self.visibleAccounts.filter { candidate in
            candidate.id != live.id && candidate.selectionSource != .liveSystem
                && UsageStore.codexPriorSnapshotAccountMatches(live, account: candidate)
        }
        guard matches.count == 1, let named = matches.first else { return nil }
        return (live, named)
    }

    var menuAccounts: [CodexVisibleAccount] {
        if self.hasJonesCodeConfiguration {
            guard let match = self.jonesCodeLiveAccountMatch else { return self.visibleAccounts }
            return self.visibleAccounts.filter { $0.id != match.live.id }
        }
        let orderedEnrolled = self.orderedEnrolledMenuPaths
        if orderedEnrolled.isEmpty {
            return self.visibleAccounts.filter { account in
                account.jonesCodeDisplayName != nil
                    || (account.selectionSource != .liveSystem && account.fleetProfileAlias != "default")
            }
        }
        let byHome = Dictionary(grouping: self.visibleAccounts) { account -> String? in
            guard case let .profileHome(path) = account.selectionSource else { return nil }
            return CodexHomeScope.normalizedHomePath(path)
        }
        var seenIDs: Set<String> = []
        var result: [CodexVisibleAccount] = []
        for path in orderedEnrolled {
            guard let matches = byHome[path], matches.count == 1, let account = matches.first else { continue }
            if seenIDs.insert(account.id).inserted {
                result.append(account)
            }
        }
        for account in self.visibleAccounts where account.jonesCodeDisplayName != nil {
            if seenIDs.insert(account.id).inserted {
                result.append(account)
            }
        }
        return result
    }

    var systemAccountMenuAccounts: [CodexVisibleAccount] {
        if self.hasJonesCodeConfiguration {
            let match = self.jonesCodeLiveAccountMatch
            let hiddenLiveID = match?.named.systemPromotionTarget != nil ? match?.live.id : nil
            return self.visibleAccounts.filter {
                $0.id != hiddenLiveID && ($0.isLive || $0.systemPromotionTarget != nil)
            }
        }
        guard self.hasNamedFleetRoster else { return self.visibleAccounts }
        return self.menuAccounts.filter { account in
            guard case let .profileHome(path) = account.selectionSource,
                  let home = CodexHomeScope.normalizedHomePath(path) else { return false }
            return self.enrolledMenuPaths.contains(home)
        }
    }

    func menuSnapshots(
        matching accounts: [CodexVisibleAccount],
        in snapshots: [CodexAccountUsageSnapshot]) -> [CodexAccountUsageSnapshot]
    {
        let liveMatch = self.jonesCodeLiveAccountMatch
        return accounts.compactMap { account in
            if let exact = snapshots.first(where: {
                $0.id == account.id && UsageStore.codexPriorSnapshotAccountMatches($0.account, account: account)
            }) {
                return exact
            }
            guard let liveMatch, account.id == liveMatch.named.id,
                  let live = snapshots.first(where: {
                      $0.id == liveMatch.live.id
                          && UsageStore.codexPriorSnapshotAccountMatches($0.account, account: liveMatch.live)
                  }), live.error == nil, let usage = live.snapshot else { return nil }
            // Rows and totals consume usage under the account ID displayed in the menu.
            return CodexAccountUsageSnapshot(
                account: account,
                snapshot: usage,
                error: nil,
                sourceLabel: live.sourceLabel,
                credits: live.credits)
        }
    }

    var systemAccountMenuLiveAccount: CodexVisibleAccount? {
        guard let live = self.visibleAccounts.first(where: { $0.id == self.liveVisibleAccountID }) else {
            return nil
        }
        let accounts = self.systemAccountMenuAccounts
        if let exact = accounts.first(where: { $0.id == live.id }) { return exact }
        // Match the live identity only when one enrolled profile owns it; usage selection is independent.
        let matches = accounts.filter { UsageStore.codexPriorSnapshotAccountMatches(live, account: $0) }
        return matches.count == 1 ? matches.first : nil
    }

    var omitsSummary: Bool {
        (self.hasJonesCodeConfiguration || self.menuAccounts.count < self.visibleAccounts.count)
            && self.menuActiveAccount == nil
    }

    var menuActiveAccount: CodexVisibleAccount? {
        guard let active = self.visibleAccounts.first(where: { $0.id == self.activeVisibleAccountID }) else {
            return nil
        }
        if let named = self.menuAccounts.first(where: { $0.id == active.id }) { return named }
        // Cached identity can name the live account only when exactly one presented profile matches.
        // This changes presentation, never the selected authentication source or quota identity.
        let matches = self.menuAccounts.filter { UsageStore.codexPriorSnapshotAccountMatches(active, account: $0) }
        return matches.count == 1 ? matches.first : nil
    }
}
