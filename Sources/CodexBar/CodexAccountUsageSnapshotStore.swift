import CodexBarCore
import Foundation

struct CodexAccountUsageSnapshot: Identifiable {
    let id: String
    let account: CodexVisibleAccount
    let snapshot: UsageSnapshot?
    let error: String?
    let sourceLabel: String?
    let credits: CreditsSnapshot?
    let weeklyResetCandidate: CodexWeeklyResetPublicationCandidate?

    init(
        account: CodexVisibleAccount,
        snapshot: UsageSnapshot?,
        error: String?,
        sourceLabel: String?,
        credits: CreditsSnapshot? = nil,
        weeklyResetCandidate: CodexWeeklyResetPublicationCandidate? = nil)
    {
        self.id = account.id
        self.account = account
        self.snapshot = snapshot
        self.error = error
        self.sourceLabel = sourceLabel
        self.credits = credits
        self.weeklyResetCandidate = weeklyResetCandidate.flatMap { $0.matchesCredential(of: account) ? $0 : nil }
    }
}

enum CodexMonthlyCreditPreservation {
    static func merging(
        incoming: CreditsSnapshot?,
        prior: CreditsSnapshot?,
        enrichmentFailed: Bool) -> CreditsSnapshot?
    {
        guard enrichmentFailed else { return incoming }
        guard let priorLimit = prior?.codexCreditLimit else { return incoming }
        if incoming?.codexCreditLimit != nil {
            return incoming
        }
        guard let incoming else {
            return CreditsSnapshot(
                remaining: 0,
                events: [],
                updatedAt: priorLimit.updatedAt,
                codexCreditLimit: priorLimit)
        }
        return CreditsSnapshot(
            remaining: incoming.remaining,
            events: incoming.events,
            updatedAt: incoming.updatedAt,
            codexCreditLimit: priorLimit)
    }

    enum StandaloneRefreshOutcome: Equatable {
        case published(CreditsSnapshot?)
        case notFound
    }

    static func standaloneRefreshOutcome(
        incoming: CreditsSnapshot?,
        prior: CreditsSnapshot?,
        enrichmentFailed: Bool) -> StandaloneRefreshOutcome
    {
        if let credits = self.merging(
            incoming: incoming,
            prior: prior,
            enrichmentFailed: enrichmentFailed)
        {
            return .published(credits)
        }
        if enrichmentFailed {
            return .published(nil)
        }
        return .notFound
    }

    static func shouldPublishSelectedCredits(
        enrichmentFailed: Bool,
        publishedCredits: CreditsSnapshot?,
        currentCredits: CreditsSnapshot?,
        cachedCredits: CreditsSnapshot?) -> Bool
    {
        if !enrichmentFailed || publishedCredits != nil {
            return true
        }
        return currentCredits?.codexCreditLimit == nil && cachedCredits?.codexCreditLimit == nil
    }

    static func hydrationCredits(
        existingCredits: CreditsSnapshot?,
        persistedCredits: CreditsSnapshot?) -> CreditsSnapshot?
    {
        guard existingCredits == nil else { return nil }
        return persistedCredits
    }
}

protocol CodexAccountUsageSnapshotStoring: Sendable {
    func load(for accounts: [CodexVisibleAccount]) -> [CodexAccountUsageSnapshot]
    /// Writes to the shared cache supply a retention policy for rows outside the refresh.
    func store(_ snapshots: [CodexAccountUsageSnapshot], retaining: CodexAccountSnapshotCacheRetention)
}

struct FileCodexAccountUsageSnapshotStore: CodexAccountUsageSnapshotStoring, @unchecked Sendable {
    private struct Payload: Codable {
        let version: Int
        let records: [Record]
    }

    private struct Record: Codable {
        let id: String
        let accountIdentity: AccountIdentity?
        let snapshot: UsageSnapshot?
        var error: String?
        let sourceLabel: String?
        let credits: CreditsSnapshot?
        var weeklyResetCandidate: CodexWeeklyResetPublicationCandidate?
    }

    private struct AccountIdentity: Codable, Equatable {
        let normalizedEmail: String?
        let workspaceAccountID: String?
        let authFingerprint: String?
        let storedAccountID: UUID?
        let selectionSource: CodexActiveSource?

        init(account: CodexVisibleAccount) {
            self.normalizedEmail = CodexIdentityResolver.normalizeEmail(account.email)
            self.workspaceAccountID = CodexOpenAIWorkspaceResolver.normalizeWorkspaceAccountID(
                account.workspaceAccountID)
            self.authFingerprint = CodexAuthFingerprint.normalize(account.authFingerprint)
            self.storedAccountID = account.storedAccountID
            self.selectionSource = account.selectionSource
        }

        func matches(_ account: CodexVisibleAccount, requiresCurrentCredential: Bool) -> Bool {
            guard let normalizedEmail = self.normalizedEmail,
                  normalizedEmail == CodexIdentityResolver.normalizeEmail(account.email),
                  let workspaceAccountID = self.workspaceAccountID,
                  workspaceAccountID == CodexOpenAIWorkspaceResolver.normalizeWorkspaceAccountID(
                      account.workspaceAccountID)
            else {
                return false
            }
            return !requiresCurrentCredential || (self.selectionSource == account.selectionSource &&
                self.authFingerprint == CodexAuthFingerprint.normalize(account.authFingerprint))
        }
    }

    private static let currentVersion = 1
    private let fileURL: URL
    private let fileManager: FileManager

    init(fileURL: URL = Self.defaultURL(), fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    func load(for accounts: [CodexVisibleAccount]) -> [CodexAccountUsageSnapshot] {
        guard let payload = self.loadPayload() else { return [] }
        let accountsByID = Dictionary(grouping: accounts, by: \.id)
        let snapshots = payload.records.compactMap { record -> CodexAccountUsageSnapshot? in
            guard let matches = accountsByID[record.id], matches.count == 1, let account = matches.first,
                  let identity = record.accountIdentity, identity.matches(account, requiresCurrentCredential: false)
            else { return nil }
            let matchesCurrentCredential = identity.matches(account, requiresCurrentCredential: true)
            guard matchesCurrentCredential || record.snapshot != nil || record.credits != nil else { return nil }
            return CodexAccountUsageSnapshot(
                account: account,
                snapshot: Self.relabelSnapshot(record.snapshot, for: account),
                error: matchesCurrentCredential ? record.error : nil,
                sourceLabel: record.sourceLabel,
                credits: record.credits,
                weeklyResetCandidate: matchesCurrentCredential ? Self.relabelCandidate(record, for: account) : nil)
        }
        let snapshotsByID = Dictionary(grouping: snapshots, by: \.id)
        return snapshots.filter { snapshotsByID[$0.id]?.count == 1 }
    }

    func store(_ snapshots: [CodexAccountUsageSnapshot]) {
        self.writePayload(Payload(version: Self.currentVersion, records: Self.records(from: snapshots)))
    }

    private static func records(from snapshots: [CodexAccountUsageSnapshot]) -> [Record] {
        snapshots.compactMap { snapshot in
            let identity = AccountIdentity(account: snapshot.account)
            guard identity.normalizedEmail != nil, identity.workspaceAccountID != nil else { return nil }
            return Record(
                id: snapshot.id,
                accountIdentity: identity,
                snapshot: snapshot.snapshot,
                error: snapshot.error,
                sourceLabel: snapshot.sourceLabel,
                credits: snapshot.credits,
                weeklyResetCandidate: snapshot.weeklyResetCandidate)
        }
    }

    private func writePayload(_ payload: Payload) {
        let directory = self.fileURL.deletingLastPathComponent()
        do {
            if !self.fileManager.fileExists(atPath: directory.path) {
                try self.fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(payload).write(to: self.fileURL, options: [.atomic])
            #if os(macOS)
            try self.fileManager.setAttributes([
                .posixPermissions: NSNumber(value: Int16(0o600)),
            ], ofItemAtPath: self.fileURL.path)
            #endif
        } catch {
            // Snapshot hydration is best-effort; never make menu refresh fail because disk cache failed.
        }
    }

    private static func relabelSnapshot(_ snapshot: UsageSnapshot?, for account: CodexVisibleAccount)
        -> UsageSnapshot?
    {
        guard let snapshot else { return nil }
        let identity = snapshot.identity(for: .codex)
        return snapshot.withIdentity(ProviderIdentitySnapshot(
            providerID: .codex,
            accountEmail: account.email,
            accountOrganization: identity?.accountOrganization,
            loginMethod: identity?.loginMethod ?? account.workspaceLabel))
    }

    private static func relabelCandidate(
        _ record: Record,
        for account: CodexVisibleAccount) -> CodexWeeklyResetPublicationCandidate?
    {
        // Version 1 could persist evidence beside a replacement fingerprint. The candidate needs its own binding.
        guard let candidate = record.weeklyResetCandidate,
              candidate.matchesCredential(of: account),
              let snapshot = relabelSnapshot(candidate.snapshot, for: account)
        else {
            return nil
        }
        return CodexWeeklyResetPublicationCandidate(
            firstObservedAt: candidate.firstObservedAt,
            createdAt: candidate.createdAt,
            snapshot: snapshot,
            credentialBinding: candidate.credentialBinding)
    }

    static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent(JonesStateRoot.path("CodexBar"), isDirectory: true) // JONES(trial-identity)
            .appendingPathComponent("codex-account-snapshots.json", isDirectory: false)
    }

    /// Retain configured accounts omitted by a partial write and keep credential-bound data only when verified.
    func store(_ snapshots: [CodexAccountUsageSnapshot], retaining: CodexAccountSnapshotCacheRetention) {
        let cached = self.loadPayload()
        var records = Self.records(from: snapshots)
        let updatedIDs = Set(records.map(\.id))
        let updatedSources = records.compactMap { $0.accountIdentity?.selectionSource }
        for var record in cached?.records ?? [] where !updatedIDs.contains(record.id) {
            guard let identity = record.accountIdentity, let source = identity.selectionSource,
                  retaining.includes(source), !updatedSources.contains(source)
            else { continue }
            let account = retaining.verifiedAccounts.first { $0.selectionSource == source }
            if let account, !identity.matches(account, requiresCurrentCredential: false) { continue }
            if account.map({ identity.matches($0, requiresCurrentCredential: true) }) != true {
                guard record.snapshot != nil || record.credits != nil else { continue }
                record.error = nil
                record.weeklyResetCandidate = nil
            }
            records.append(record)
        }
        self.writePayload(Payload(version: Self.currentVersion, records: records))
    }

    private func loadPayload() -> Payload? {
        guard self.fileManager.fileExists(atPath: self.fileURL.path),
              let data = try? Data(contentsOf: self.fileURL),
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.version == Self.currentVersion
        else { return nil }
        return payload
    }
}

struct CodexAccountSnapshotCacheRetention: Sendable {
    let configuredSources: [CodexActiveSource]
    let verifiedAccounts: [CodexVisibleAccount]
    let managedAccountStoreUnreadable: Bool

    func includes(_ source: CodexActiveSource) -> Bool {
        if self.managedAccountStoreUnreadable, case .managedAccount = source { return true }
        return self.configuredSources.contains(source)
    }
}
