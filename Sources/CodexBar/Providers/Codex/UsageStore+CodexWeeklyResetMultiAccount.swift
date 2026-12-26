import CodexBarCore
import Foundation

extension CodexAccountUsageSnapshot {
    func hasSameCredential(as account: CodexVisibleAccount) -> Bool {
        self.account.weeklyResetCredentialBinding == account.weeklyResetCredentialBinding
    }

    func weeklyResetCandidate(matching account: CodexVisibleAccount) -> CodexWeeklyResetPublicationCandidate? {
        self.weeklyResetCandidate.flatMap { $0.matchesCredential(of: account) ? $0 : nil }
    }

    func withWeeklyResetCandidate(_ candidate: CodexWeeklyResetPublicationCandidate?) -> Self {
        Self(
            account: self.account,
            snapshot: self.snapshot,
            error: self.error,
            sourceLabel: self.sourceLabel,
            credits: self.credits,
            weeklyResetCandidate: candidate)
    }
}

extension CodexVisibleAccount {
    func hasUnavailableManagedAuth(readableIDs: Set<UUID>) -> Bool {
        guard case let .managedAccount(id) = self.selectionSource else { return false }
        return !readableIDs.contains(id)
    }
}

extension UsageStore {
    struct CodexAccountFetchResult {
        let index: Int
        let account: CodexVisibleAccount
        let outcome: ProviderFetchOutcome?
        let limitResetOwnerKey: CodexLimitResetOwnerKey?
        let pendingWeeklyResetCandidate: CodexWeeklyResetPublicationCandidate?
        let withheldSuccess: ProviderFetchResult?
        let requiresCurrentCredential: Bool

        @MainActor
        func admitsCurrentCredential(in projection: CodexVisibleAccountProjection) -> Bool {
            !self.requiresCurrentCredential || UsageStore.currentCodexVisibleAccount(
                matching: self.account,
                projection: projection,
                allowProviderAccountAuthFingerprintMismatch: false) != nil
        }

        func candidate(for prior: CodexAccountUsageSnapshot?) -> CodexWeeklyResetPublicationCandidate? {
            prior?.hasSameCredential(as: self.account) == true ? self.pendingWeeklyResetCandidate : nil
        }
    }

    struct CodexAccountFetchRequest {
        let index: Int
        let account: CodexVisibleAccount
        let previousSnapshot: UsageSnapshot?
        let previousSourceLabel: String?
        let missingWindowBackfillSnapshot: UsageSnapshot?
        let limitResetOwnerKey: CodexLimitResetOwnerKey?
        let pendingWeeklyResetCandidate: CodexWeeklyResetPublicationCandidate?
        let descriptor: ProviderDescriptor
        let context: ProviderFetchContext
        let resetCreditsFetcher: CodexResetCreditsFetcher
    }

    static func codexSnapshotsRetainingCandidate(
        _ prior: CodexAccountUsageSnapshot?,
        candidate: CodexWeeklyResetPublicationCandidate?) -> [CodexAccountUsageSnapshot]
    {
        prior.map { [$0.withWeeklyResetCandidate(candidate)] } ?? []
    }

    /// Stores fan-out rows and schedules weekly-reset follow-ups for the fetched rows. When `priorSnapshots` is
    /// supplied (an account-scoped follow-up), only the fetched rows are replaced and every other row is kept.
    func storeCodexVisibleAccountRefreshRows(
        _ fetched: [CodexAccountUsageSnapshot],
        priorSnapshots: [CodexAccountUsageSnapshot]?,
        results: [CodexAccountFetchResult],
        projection: CodexVisibleAccountProjection) -> [CodexAccountUsageSnapshot]
    {
        let fetchedIDs = Set(results.map(\.account.id))
        let merged = priorSnapshots.map {
            Self.codexAccountSnapshots($0, replacingFetched: fetchedIDs, with: fetched)
        } ?? fetched
        let currentSnapshots = Self.codexAccountSnapshots(merged, reconciledWith: projection)
        if results.contains(where: { !$0.admitsCurrentCredential(in: projection) }) {
            self.storeCodexWeeklyResetRowsAfterCredentialChange(currentSnapshots, projection: projection)
        } else {
            self.codexAccountSnapshots = currentSnapshots
            self.storeCodexAccountSnapshotsPreservingUnavailable(currentSnapshots, projection: projection)
        }
        for row in currentSnapshots where fetchedIDs.contains(row.id) {
            self.scheduleCodexWeeklyResetFollowUp(for: row.account, candidate: row.weeklyResetCandidate)
        }
        return currentSnapshots
    }

    func storeCodexAccountSnapshotsPreservingUnavailable(
        _ snapshots: [CodexAccountUsageSnapshot],
        projection suppliedProjection: CodexVisibleAccountProjection? = nil)
    {
        guard let snapshotStore = self.codexAccountUsageSnapshotStore else { return }
        let projection = suppliedProjection ?? self.freshCodexVisibleAccountProjectionForAccountRefresh()
        let managed = self.settings.codexAccountReconciliationSnapshot.storedAccounts
        let configuredSources: [CodexActiveSource] = [.liveSystem]
            + managed.map { .managedAccount(id: $0.id) }
            + projection.configuredProfileHomePaths.map { .profileHome(path: $0) }
        let readableManagedIDs = self.codexManagedAccountIDsWithReadableAuth()
        // Managed rows can also retain saved workspace and fingerprint fields when their auth file is unreadable.
        let availableAccounts = projection.visibleAccounts.filter { account in
            (account.authFingerprint != nil || account.workspaceAccountID != nil) &&
                !account.hasUnavailableManagedAuth(readableIDs: readableManagedIDs)
        }
        let verifiedAccounts = availableAccounts.filter { $0.authFingerprint != nil && $0.workspaceAccountID != nil }
        let retention = CodexAccountSnapshotCacheRetention(
            configuredSources: configuredSources,
            verifiedAccounts: verifiedAccounts,
            managedAccountStoreUnreadable: projection.hasUnreadableAddedAccountStore)
        let records = snapshots.compactMap { row -> CodexAccountUsageSnapshot? in
            let source = row.account.selectionSource
            guard retention.includes(source) else { return nil }
            if verifiedAccounts.contains(where: { $0.id == row.id && $0.selectionSource == source }) {
                return Self.codexAccountSnapshot(row, reconciledWith: projection)
            }
            let sourceIsAvailable = availableAccounts.contains { $0.selectionSource == source }
            return sourceIsAvailable ? row : row.withWeeklyResetCandidate(nil)
        }
        snapshotStore.store(records, retaining: retention)
    }

    static func isCodexMissingCredentialFailure(_ error: Error) -> Bool {
        if case .notFound? = error as? CodexOAuthCredentialsError { return true }
        if case .noAvailableStrategy(.codex)? = error as? ProviderFetchError { return true }
        return CodexUIErrorMapper.looksCodexCLILoginRequired(lower: error.localizedDescription.lowercased())
    }

    func codexPriorAccountSnapshots(
        for accounts: [CodexVisibleAccount],
        readableIDs: Set<UUID>) -> [CodexAccountUsageSnapshot]
    {
        // A temporarily unavailable account can be absent from memory while its row survives on disk.
        var snapshots = self.codexAccountSnapshots
        let uncachedAccounts = accounts.filter { Self.codexPriorAccountSnapshot(matching: $0, in: snapshots) == nil }
        if !uncachedAccounts.isEmpty {
            snapshots += self.codexAccountUsageSnapshotStore?.load(for: uncachedAccounts) ?? []
        }
        return snapshots.map { row in
            row.account.hasUnavailableManagedAuth(readableIDs: readableIDs) ? row.withWeeklyResetCandidate(nil) : row
        }
    }

    func codexCachedSnapshotToPreserve(
        after error: Error,
        message: String,
        account: CodexVisibleAccount,
        cache: (prior: CodexAccountUsageSnapshot?, managedAuthWasUnavailable: Bool)) -> CodexAccountUsageSnapshot?
    {
        if cache.managedAuthWasUnavailable, Self.isCodexMissingCredentialFailure(error) {
            return cache.prior ?? self.codexAccountUsageSnapshotStore?.load(for: [account]).first
        }
        guard cache.prior?.snapshot != nil || cache.prior?.credits != nil,
              Self.shouldPreserveCodexAccountSnapshotOnFailure(message) else { return nil }
        return cache.prior
    }

    /// Replaces only the fetched rows of an account-scoped refresh, keeping every other row and its position.
    static func codexAccountSnapshots(
        _ prior: [CodexAccountUsageSnapshot],
        replacingFetched fetchedIDs: Set<String>,
        with fetched: [CodexAccountUsageSnapshot]) -> [CodexAccountUsageSnapshot]
    {
        let fetchedByID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var merged = prior.compactMap { row in fetchedIDs.contains(row.id) ? fetchedByID[row.id] : row }
        merged += fetched.filter { row in !prior.contains { $0.id == row.id } }
        return merged
    }

    static func codexAccountSnapshots(
        _ snapshots: [CodexAccountUsageSnapshot],
        reconciledWith projection: CodexVisibleAccountProjection) -> [CodexAccountUsageSnapshot]
    {
        snapshots.compactMap { Self.codexAccountSnapshot($0, reconciledWith: projection) }
    }

    static func codexAccountSnapshot(
        _ row: CodexAccountUsageSnapshot,
        reconciledWith projection: CodexVisibleAccountProjection) -> CodexAccountUsageSnapshot?
    {
        guard let currentAccount = currentCodexVisibleAccount(
            matching: row.account,
            projection: projection,
            allowProviderAccountAuthFingerprintMismatch: row.snapshot != nil || row.credits != nil)
        else { return nil }
        guard currentAccount != row.account else { return row }
        return CodexAccountUsageSnapshot(
            account: currentAccount,
            snapshot: Self.codexVisibleAccountSnapshotRelabeledForCurrentProjection(
                row.snapshot, account: currentAccount),
            error: row.hasSameCredential(as: currentAccount) ? row.error : nil,
            sourceLabel: row.sourceLabel,
            credits: row.credits,
            weeklyResetCandidate: row.weeklyResetCandidate(matching: currentAccount))
    }
}
