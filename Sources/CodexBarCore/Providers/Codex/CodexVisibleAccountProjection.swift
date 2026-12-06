#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public struct CodexVisibleAccount: Equatable, Identifiable, Sendable {
    public let id: String
    public let email: String
    // Presentation metadata from enrolled profile homes; never an authentication or account identity.
    public let fleetProfileAlias: String?
    public let jonesCodeProfile: JonesCodeProviderDiscovery.CodexProfile?
    public var jonesCodeDisplayName: String? {
        self.jonesCodeProfile?.displayName
    }

    public let workspaceLabel: String?
    public private(set) var displayDiscriminator: String?
    public let workspaceAccountID: String?
    public let authFingerprint: String?
    // JONES(fleet-system-promotion): retain target provenance independently of usage selection.
    public let systemPromotionTarget: JonesCodexSystemPromotionTarget?
    public let storedAccountID: UUID?
    public let selectionSource: CodexActiveSource
    public let isActive: Bool
    public let isLive: Bool
    public let canReauthenticate: Bool
    public let canRemove: Bool

    public init(
        id: String,
        email: String,
        workspaceLabel: String? = nil,
        workspaceAccountID: String? = nil,
        authFingerprint: String? = nil,
        storedAccountID: UUID?,
        selectionSource: CodexActiveSource,
        isActive: Bool,
        isLive: Bool,
        canReauthenticate: Bool,
        canRemove: Bool,
        systemPromotionTarget: JonesCodexSystemPromotionTarget? = nil,
        fleetProfileAlias: String? = nil,
        jonesCodeProfile: JonesCodeProviderDiscovery.CodexProfile? = nil)
    {
        self.id = id
        self.email = email
        self.fleetProfileAlias = fleetProfileAlias
        self.jonesCodeProfile = jonesCodeProfile
        self.workspaceLabel = Self.normalizeWorkspaceLabel(workspaceLabel)
        self.workspaceAccountID = workspaceAccountID
        self.authFingerprint = CodexAuthFingerprint.normalize(authFingerprint)
        self.systemPromotionTarget = systemPromotionTarget ?? storedAccountID.map { .managedAccount($0) }
        self.storedAccountID = storedAccountID
        self.selectionSource = selectionSource
        self.isActive = isActive
        self.isLive = isLive
        self.canReauthenticate = canReauthenticate
        self.canRemove = canRemove
    }

    public var displayName: String {
        if let jonesCodeDisplayName { return jonesCodeDisplayName }
        guard let label = self.disambiguatedWorkspaceLabel ?? self.workspaceLabel else { return self.email }
        return "\(self.email) — \(label)"
    }

    public var menuDisplayName: String {
        if let jonesCodeDisplayName {
            return self.displayDiscriminator.map { jonesCodeDisplayName + " · " + $0 } ?? jonesCodeDisplayName
        }
        guard let menuWorkspaceLabel else { return self.email }
        return "\(self.email) — \(menuWorkspaceLabel)"
    }

    public var menuWorkspaceLabel: String? {
        if let disambiguatedWorkspaceLabel {
            return disambiguatedWorkspaceLabel
        }
        guard let workspaceLabel, workspaceLabel.compare("Personal", options: [.caseInsensitive]) != .orderedSame else {
            return nil
        }
        return workspaceLabel
    }

    private var disambiguatedWorkspaceLabel: String? {
        guard let displayDiscriminator else { return nil }
        return "\(self.workspaceLabel ?? "Workspace") · \(displayDiscriminator)"
    }

    static func disambiguating(_ accounts: [Self]) -> [Self] {
        let unlabeled = accounts.map { account in
            var result = account
            result.displayDiscriminator = nil
            return result
        }
        let groups = Dictionary(grouping: unlabeled, by: { $0.menuDisplayName.lowercased() })
        return unlabeled.map { account in
            var result = account
            let group = groups[account.menuDisplayName.lowercased()] ?? []
            guard group.count > 1 else { return result }
            // Workspace identity survives active-account changes and promotion to the system account.
            // Hash it rather than exposing any part of the provider ID or a profile's filesystem path.
            var identity = account.displayIdentity
            if group.count(where: { $0.displayIdentity == identity }) > 1 {
                identity += "\0\(account.displaySourceIdentity)"
            }
            result.displayDiscriminator = SHA256.hash(data: Data(identity.utf8))
                .prefix(4).map { String(format: "%02x", $0) }.joined()
            return result
        }
    }

    private var displayIdentity: String {
        ManagedCodexAccount.normalizeWorkspaceAccountID(self.workspaceAccountID)
            ?? self.storedAccountID?.uuidString.lowercased() ?? self.id
    }

    private var displaySourceIdentity: String {
        // Profile homes remain separate even when they contain the same workspace credentials.
        if case let .profileHome(path) = self.selectionSource {
            return "profile:\(CodexHomeScope.normalizedHomePath(path) ?? path)"
        }
        return self.storedAccountID.map { "stored:\($0.uuidString.lowercased())" } ?? "system"
    }

    public var authenticationHealthLabel: String? {
        guard !self.isLive, self.authFingerprint == nil,
              self.storedAccountID != nil || (self.jonesCodeProfile != nil && self.email.isEmpty)
        else { return nil }
        return "Missing auth"
    }

    private static func normalizeWorkspaceLabel(_ workspaceLabel: String?) -> String? {
        guard let trimmed = workspaceLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

public struct CodexVisibleAccountProjection: Equatable, Sendable {
    public let visibleAccounts: [CodexVisibleAccount]
    public let activeVisibleAccountID: String?
    public let liveVisibleAccountID: String?
    public let hasUnreadableAddedAccountStore: Bool
    public let fleetProfileHomePaths: [String]
    public let configuredProfileHomePaths: [String]

    public init(
        visibleAccounts: [CodexVisibleAccount],
        activeVisibleAccountID: String?,
        liveVisibleAccountID: String?,
        hasUnreadableAddedAccountStore: Bool,
        fleetProfileHomePaths: [String] = [],
        configuredProfileHomePaths: [String] = [])
    {
        self.visibleAccounts = CodexVisibleAccount.disambiguating(visibleAccounts)
        self.activeVisibleAccountID = activeVisibleAccountID
        self.liveVisibleAccountID = liveVisibleAccountID
        self.hasUnreadableAddedAccountStore = hasUnreadableAddedAccountStore
        self.fleetProfileHomePaths = fleetProfileHomePaths
        self.configuredProfileHomePaths = configuredProfileHomePaths
    }

    public var showsAccountSelection: Bool {
        self.visibleAccounts.count > 1 || (self.activeVisibleAccountID == nil && !self.visibleAccounts.isEmpty)
    }

    public func source(forVisibleAccountID id: String) -> CodexActiveSource? {
        self.visibleAccounts.first { $0.id == id }?.selectionSource
    }
}

extension DefaultCodexAccountReconciler {
    public func loadVisibleAccounts() -> CodexVisibleAccountProjection {
        CodexVisibleAccountProjection.make(from: self.loadSnapshot())
    }
}

extension CodexVisibleAccountProjection {
    public static func make(from snapshot: CodexAccountReconciliationSnapshot) -> CodexVisibleAccountProjection {
        let resolvedActiveSource = CodexActiveSourceResolver.resolve(from: snapshot).resolvedSource
        var drafts = Self.storedAccountDrafts(from: snapshot)

        Self.reconcileLiveSystemDraft(in: &drafts, snapshot: snapshot)

        let livePath = snapshot.liveSystemAccount.flatMap { CodexHomeScope.normalizedHomePath($0.codexHomePath) }
        let managedPaths = Set(snapshot.storedAccounts.compactMap {
            CodexHomeScope.normalizedHomePath($0.managedHomePath)
        })
        for profileAccount in snapshot.profileHomeAccounts {
            let profilePath = CodexHomeScope.normalizedHomePath(profileAccount.codexHomePath)
            guard let profilePath else { continue }
            let isFleetProfile = snapshot.fleetProfileHomePaths.contains(profilePath)
            if snapshot.jonesCodeProfiles[profilePath] != nil,
               drafts.contains(where: { draft in
                   draft.selectionSource == resolvedActiveSource
                       && Self.homePath(for: draft.selectionSource, snapshot: snapshot) == profilePath
               })
            {
                continue
            }
            guard isFleetProfile || (profilePath != livePath && !managedPaths.contains(profilePath)) else {
                continue
            }
            if isFleetProfile {
                let profileIdentity = snapshot.runtimeIdentity(for: profileAccount)
                drafts.removeAll { draft in
                    // Preserve an explicitly selected source until the user selects its fleet replacement.
                    guard draft.selectionSource != resolvedActiveSource else { return false }
                    switch draft.selectionSource {
                    case .liveSystem:
                        return livePath == profilePath
                    case let .managedAccount(id):
                        let sameHome = snapshot.storedAccounts.first { $0.id == id }.flatMap {
                            CodexHomeScope.normalizedHomePath($0.managedHomePath)
                        } == profilePath
                        let missingMatchingAuth = draft.authFingerprint == nil && CodexIdentityMatcher.matches(
                            draft.identity,
                            lhsEmail: draft.email,
                            profileIdentity,
                            rhsEmail: profileAccount.email)
                        return sameHome || missingMatchingAuth
                    case .profileHome:
                        return false
                    }
                }
            }
            drafts.append(VisibleAccountDraft(
                email: Self.normalizeVisibleEmail(profileAccount.email),
                workspaceLabel: Self.normalizeWorkspaceLabel(profileAccount.workspaceLabel),
                workspaceAccountID: profileAccount.workspaceAccountID,
                authFingerprint: profileAccount.authFingerprint,
                storedAccountID: nil,
                selectionSource: .profileHome(path: profilePath),
                isLive: false,
                canReauthenticate: false,
                canRemove: false,
                identity: snapshot.runtimeIdentity(for: profileAccount),
                systemPromotionTarget: JonesCodexFleetPromotionTarget(
                    profile: profileAccount,
                    fleetHomePaths: snapshot.fleetProfileHomePaths).map { .fleetProfile($0) }))
        }

        let representedHomes = Set(drafts.compactMap { Self.homePath(for: $0.selectionSource, snapshot: snapshot) })
        for path in snapshot.jonesCodeProfiles.keys.sorted() where !representedHomes.contains(path) {
            drafts.append(VisibleAccountDraft(
                email: "",
                workspaceLabel: nil,
                workspaceAccountID: nil,
                authFingerprint: nil,
                storedAccountID: nil,
                selectionSource: .profileHome(path: path),
                isLive: false,
                canReauthenticate: false,
                canRemove: false,
                identity: .unresolved))
        }
        let groupedByEmail = Dictionary(grouping: drafts.indices, by: { drafts[$0].email })
        let visibleAccounts = drafts.map { draft in
            let id = Self.visibleAccountID(for: draft, emailGroupSize: groupedByEmail[draft.email]?.count ?? 0)
            let isActive = switch resolvedActiveSource {
            case .liveSystem:
                draft.selectionSource == .liveSystem
            case let .managedAccount(id):
                draft.selectionSource == .managedAccount(id: id)
            case let .profileHome(path):
                draft.selectionSource == .profileHome(path: path)
            }

            return CodexVisibleAccount(
                id: id,
                email: draft.email,
                workspaceLabel: draft.workspaceLabel,
                workspaceAccountID: draft.workspaceAccountID,
                authFingerprint: draft.authFingerprint,
                storedAccountID: draft.storedAccountID,
                selectionSource: draft.selectionSource,
                isActive: isActive,
                isLive: draft.isLive,
                canReauthenticate: draft.canReauthenticate,
                canRemove: draft.canRemove,
                systemPromotionTarget: draft.systemPromotionTarget,
                fleetProfileAlias: Self.fleetProfileAlias(
                    for: draft.selectionSource,
                    enrolledHomePaths: snapshot.fleetProfileHomePaths),
                jonesCodeProfile: Self.homePath(for: draft.selectionSource, snapshot: snapshot).flatMap {
                    snapshot.jonesCodeProfiles[$0]
                })
        }.sorted { lhs, rhs in
            if lhs.email != rhs.email {
                return lhs.email < rhs.email
            }
            if lhs.isLive != rhs.isLive {
                return lhs.isLive && !rhs.isLive
            }
            if lhs.displayName != rhs.displayName {
                return lhs.displayName < rhs.displayName
            }
            return lhs.id < rhs.id
        }

        return CodexVisibleAccountProjection(
            visibleAccounts: visibleAccounts,
            activeVisibleAccountID: visibleAccounts.first { $0.isActive }?.id,
            liveVisibleAccountID: visibleAccounts.first { $0.isLive }?.id,
            hasUnreadableAddedAccountStore: snapshot.hasUnreadableAddedAccountStore,
            fleetProfileHomePaths: snapshot.fleetProfileHomePaths,
            configuredProfileHomePaths: snapshot.profileHomePaths)
    }

    private static func reconcileLiveSystemDraft(
        in drafts: inout [VisibleAccountDraft], snapshot: CodexAccountReconciliationSnapshot)
    {
        guard let liveAccount = snapshot.liveSystemAccount else { return }
        let email = Self.normalizeVisibleEmail(liveAccount.email)
        let identity = snapshot.runtimeIdentity(for: liveAccount)
        let matchingStoredID = snapshot.matchingStoredAccountForLiveSystemAccount?.id
        let index = matchingStoredID.flatMap { id in drafts.firstIndex { $0.storedAccountID == id } }
            ?? drafts.firstIndex {
                CodexIdentityMatcher.matches($0.identity, lhsEmail: $0.email, identity, rhsEmail: email)
            }
        let existing = index.map { drafts[$0] }
        let liveDraft = VisibleAccountDraft(
            email: existing?.email ?? email,
            workspaceLabel: Self.normalizeWorkspaceLabel(liveAccount.workspaceLabel) ?? existing?.workspaceLabel,
            workspaceAccountID: liveAccount.workspaceAccountID ?? existing?.workspaceAccountID,
            authFingerprint: liveAccount.authFingerprint ?? existing?.authFingerprint,
            storedAccountID: existing?.storedAccountID,
            selectionSource: .liveSystem,
            isLive: true,
            canReauthenticate: existing?.canReauthenticate ?? true,
            canRemove: existing?.canRemove ?? false,
            identity: identity)
        if let index {
            drafts[index] = liveDraft
        } else {
            drafts.append(liveDraft)
        }
    }

    private static func homePath(
        for source: CodexActiveSource, snapshot: CodexAccountReconciliationSnapshot) -> String?
    {
        let path: String? = switch source {
        case .liveSystem: snapshot.liveSystemAccount?.codexHomePath
        case let .managedAccount(id): snapshot.storedAccounts.first { $0.id == id }?.managedHomePath
        case let .profileHome(path): path
        }
        return path.flatMap { CodexHomeScope.normalizedHomePath($0) }
    }

    private static func fleetProfileAlias(for source: CodexActiveSource, enrolledHomePaths: [String]) -> String? {
        guard case let .profileHome(path) = source, enrolledHomePaths.contains(path) else { return nil }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private static func storedAccountDrafts(
        from snapshot: CodexAccountReconciliationSnapshot) -> [VisibleAccountDraft]
    {
        var drafts: [VisibleAccountDraft] = []
        for storedAccount in snapshot.storedAccounts {
            let normalizedEmail = snapshot.runtimeEmail(for: storedAccount)
            let remoteIdentity = snapshot.managedRemoteIdentity(for: storedAccount)
            let remoteWorkspaceAccountID: String? = switch remoteIdentity {
            case let .providerAccount(id):
                ManagedCodexAccount.normalizeWorkspaceAccountID(id)
            case .emailOnly, .unresolved:
                nil
            }
            drafts.append(VisibleAccountDraft(
                email: normalizedEmail,
                workspaceLabel: Self.normalizeWorkspaceLabel(storedAccount.workspaceLabel),
                workspaceAccountID: remoteWorkspaceAccountID,
                authFingerprint: storedAccount.authFingerprint,
                storedAccountID: storedAccount.id,
                selectionSource: .managedAccount(id: storedAccount.id),
                isLive: false,
                canReauthenticate: true,
                canRemove: true,
                identity: remoteIdentity))
        }

        return drafts
    }

    private static func normalizeVisibleEmail(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizeWorkspaceLabel(_ workspaceLabel: String?) -> String? {
        guard let trimmed = workspaceLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func visibleAccountID(for draft: VisibleAccountDraft, emailGroupSize: Int) -> String {
        guard emailGroupSize > 1 || draft.email.isEmpty else { return draft.email }

        switch draft.selectionSource {
        case .liveSystem:
            return "live:\(CodexIdentityMatcher.selectionKey(for: draft.identity, fallbackEmail: draft.email))"
        case let .managedAccount(id):
            return "managed:\(id.uuidString.lowercased())"
        case let .profileHome(path):
            return "profile:\(path)"
        }
    }
}

private struct VisibleAccountDraft {
    let email: String
    let workspaceLabel: String?
    let workspaceAccountID: String?
    let authFingerprint: String?
    let storedAccountID: UUID?
    let selectionSource: CodexActiveSource
    let isLive: Bool
    let canReauthenticate: Bool
    let canRemove: Bool
    let identity: CodexIdentity
    var systemPromotionTarget: JonesCodexSystemPromotionTarget?
}
