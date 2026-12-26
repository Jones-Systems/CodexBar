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
        // A configured source can lack a visible account or have only a placeholder while auth is unavailable.
        // Managed rows can also retain saved workspace and fingerprint fields when their auth file is unreadable.
        let unavailableSources = configuredSources.filter { source in
            if case let .managedAccount(id) = source, !readableManagedIDs.contains(id) { return true }
            return !projection.visibleAccounts.contains { account in
                account
                    .selectionSource == source && (account.authFingerprint != nil || account.workspaceAccountID != nil)
            }
        }
        let retention = CodexAccountSnapshotCacheRetention(
            unavailableSources: unavailableSources,
            managedAccountStoreUnreadable: projection.hasUnreadableAddedAccountStore)
        let records = snapshots.compactMap { row -> CodexAccountUsageSnapshot? in
            let source = row.account.selectionSource
            if retention.includes(source) { return row.withWeeklyResetCandidate(nil) }
            return configuredSources.contains(source) ? row : nil
        }
        snapshotStore.store(records, retaining: retention)
    }

    static func isCodexMissingCredentialFailure(_ error: Error) -> Bool {
        if case .notFound? = error as? CodexOAuthCredentialsError { return true }
        if case .noAvailableStrategy(.codex)? = error as? ProviderFetchError { return true }
        return false
    }

    func codexSnapshotsClearingUnavailableCandidates(readableIDs: Set<UUID>) -> [CodexAccountUsageSnapshot] {
        self.codexAccountSnapshots.map { row in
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
        guard cache.prior?.snapshot != nil,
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
        snapshots.compactMap { snapshot in
            guard let currentAccount = currentCodexVisibleAccount(
                matching: snapshot.account,
                projection: projection,
                allowProviderAccountAuthFingerprintMismatch: snapshot.error == nil)
            else { return nil }
            guard currentAccount != snapshot.account else { return snapshot }
            return CodexAccountUsageSnapshot(
                account: currentAccount,
                snapshot: codexVisibleAccountSnapshotRelabeledForCurrentProjection(
                    snapshot.snapshot,
                    account: currentAccount),
                error: snapshot.error,
                sourceLabel: snapshot.sourceLabel,
                credits: snapshot.credits,
                weeklyResetCandidate: snapshot.weeklyResetCandidate(matching: currentAccount))
        }
    }
}
