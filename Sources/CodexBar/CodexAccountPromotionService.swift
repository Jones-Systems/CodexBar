import CodexBarCore
import Darwin
import Foundation

@MainActor
protocol CodexAccountReconciliationSnapshotLoading {
    func loadSnapshot() -> CodexAccountReconciliationSnapshot
}

protocol CodexAuthMaterialReading: Sendable {
    func readAuthData(homeURL: URL) throws -> Data?
}

protocol CodexLiveAuthSwapping: Sendable {
    func swapLiveAuthData(_ data: Data, liveHomeURL: URL) throws
}

@MainActor
protocol CodexActiveSourceWriting {
    func writeCodexActiveSource(_ source: CodexActiveSource)
}

@MainActor
protocol CodexAccountScopedRefreshing {
    func refreshCodexAccountScopedState(allowDisabled: Bool) async
}

@MainActor
struct SettingsStoreCodexAccountReconciliationSnapshotLoader: CodexAccountReconciliationSnapshotLoading {
    private let settingsStore: SettingsStore

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    func loadSnapshot() -> CodexAccountReconciliationSnapshot {
        self.settingsStore.codexAccountReconciliationSnapshot
    }
}

struct DefaultCodexAuthMaterialReader: CodexAuthMaterialReading {
    func readAuthData(homeURL: URL) throws -> Data? {
        let authFileURL = CodexAccountPromotionService.authFileURL(for: homeURL)
        guard CodexCredentialFileAccess.fileExists(at: authFileURL) else {
            return nil
        }
        return try CodexCredentialFileAccess.read(at: authFileURL)
    }
}

struct DefaultCodexLiveAuthSwapper: CodexLiveAuthSwapping {
    func swapLiveAuthData(_ data: Data, liveHomeURL: URL) throws {
        let liveAuthURL = CodexAccountPromotionService.authFileURL(for: liveHomeURL)
        guard CodexCredentialFileAccess.permits(liveAuthURL) else { throw CodexOAuthCredentialsError.notFound }
        if try CodexCredentialFileAccess.substituteWriteForTesting(at: liveAuthURL) {
            return
        }
        try CodexCredentialFileAccess.createDirectory(forCredentialAt: liveAuthURL)

        let stagedAuthURL = liveHomeURL.appendingPathComponent(
            "auth.json.codexbar-staged-\(UUID().uuidString)",
            isDirectory: false)

        do {
            try data.write(to: stagedAuthURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o600))],
                ofItemAtPath: stagedAuthURL.path)
            try self.renameItem(at: stagedAuthURL, to: liveAuthURL)
        } catch {
            try? FileManager.default.removeItem(at: stagedAuthURL)
            throw error
        }
    }

    private func renameItem(at sourceURL: URL, to destinationURL: URL) throws {
        let sourcePath = sourceURL.path
        let destinationPath = destinationURL.path

        let result = sourcePath.withCString { sourceFS in
            destinationPath.withCString { destinationFS in
                rename(sourceFS, destinationFS)
            }
        }

        guard result == 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSFilePathErrorKey: destinationPath])
        }
    }
}

@MainActor
struct SettingsStoreCodexActiveSourceWriter: CodexActiveSourceWriting {
    private let settingsStore: SettingsStore

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    func writeCodexActiveSource(_ source: CodexActiveSource) {
        self.settingsStore.codexActiveSource = source
    }
}

@MainActor
struct UsageStoreCodexAccountScopedRefresher: CodexAccountScopedRefreshing {
    private let usageStore: UsageStore

    init(usageStore: UsageStore) {
        self.usageStore = usageStore
    }

    func refreshCodexAccountScopedState(allowDisabled: Bool) async {
        await self.usageStore.refreshCodexAccountScopedState(allowDisabled: allowDisabled)
    }
}

struct CodexAccountPromotionResult: Equatable {
    enum Outcome: Equatable {
        case promoted
        case convergedNoOp
    }

    enum DisplacedLiveDisposition: Equatable {
        case none
        case alreadyManaged(managedAccountID: UUID)
        case imported(managedAccountID: UUID)
    }

    // JONES(fleet-system-promotion): results retain the actual requested provenance.
    let target: JonesCodexSystemPromotionTarget
    var targetManagedAccountID: UUID? {
        self.target.managedAccountID
    }

    let outcome: Outcome
    let displacedLiveDisposition: DisplacedLiveDisposition
    let didMutateLiveAuth: Bool
    let resultingActiveSource: CodexActiveSource
}

enum CodexAccountPromotionError: Error, Equatable {
    // JONES(fleet-system-promotion): fail closed without managed enrollment or fallback.
    case fleetTargetUnavailable
    case fleetTargetIdentityChanged
    case fleetTargetAuthMissing
    case fleetTargetAuthUnreadable
    case fleetDestinationAmbiguous
    case fleetLaunchHomeOverride
    case targetManagedAccountNotFound
    case targetManagedAccountAuthMissing
    case targetManagedAccountAuthUnreadable
    case targetManagedAccountWorkspaceDiffersFromAuthDefault
    case liveAccountUnreadable
    case liveAccountMissingIdentityForPreservation
    case liveAccountAPIKeyOnlyUnsupported
    case displacedLiveManagedAccountConflict
    case displacedLiveImportFailed
    case managedStoreCommitFailed
    case liveAuthSwapFailed
}

/// A cancelled login remains a writer until its runner confirms termination and reap.
/// UI generations cannot provide this exclusion across panes or direct service calls.
@MainActor
final class CodexSharedAuthWriter {
    static let shared = CodexSharedAuthWriter()
    private var isHeld = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    #if DEBUG
    var _test_waitingWriterCount: Int {
        self.waiters.count
    }
    #endif

    func acquire() async {
        if !self.isHeld {
            self.isHeld = true
            return
        }
        await withCheckedContinuation { self.waiters.append($0) }
    }

    func release() {
        if self.waiters.isEmpty {
            self.isHeld = false
        } else {
            self.waiters.removeFirst().resume()
        }
    }
}

@MainActor
final class CodexAccountPromotionService {
    private static let maximumPreparationAttempts = 3

    let sharedAuthWriter: CodexSharedAuthWriter
    private let store: any ManagedCodexAccountStoring
    private let homeFactory: any ManagedCodexHomeProducing
    private let identityReader: any ManagedCodexIdentityReading
    private let workspaceResolver: any ManagedCodexWorkspaceResolving
    private let snapshotLoader: any CodexAccountReconciliationSnapshotLoading
    private let authMaterialReader: any CodexAuthMaterialReading
    private let liveAuthSwapper: any CodexLiveAuthSwapping
    private let activeSourceWriter: any CodexActiveSourceWriting
    private let accountScopedRefresher: any CodexAccountScopedRefreshing
    private let baseEnvironment: [String: String]
    private let fileManager: FileManager
    private let fleetAdmission: JonesCodexFleetPromotionAdmission

    init(
        store: any ManagedCodexAccountStoring,
        homeFactory: any ManagedCodexHomeProducing,
        identityReader: any ManagedCodexIdentityReading,
        workspaceResolver: any ManagedCodexWorkspaceResolving = DefaultManagedCodexWorkspaceResolver(),
        snapshotLoader: any CodexAccountReconciliationSnapshotLoading,
        authMaterialReader: any CodexAuthMaterialReading,
        liveAuthSwapper: any CodexLiveAuthSwapping,
        activeSourceWriter: any CodexActiveSourceWriting,
        accountScopedRefresher: any CodexAccountScopedRefreshing,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        sharedAuthWriter: CodexSharedAuthWriter = .shared,
        fleetHomePaths: @escaping @MainActor () -> [String]? = JonesCodexFleetPromotionAdmission.discoverHomePaths,
        defaultHomeURL: URL? = nil)
    {
        self.fleetAdmission = JonesCodexFleetPromotionAdmission(
            loadFleetHomePaths: fleetHomePaths,
            defaultHomeURL: defaultHomeURL ?? CodexHomeScope.ambientHomeURL(env: [:], fileManager: fileManager),
            ambientHomeURL: CodexHomeScope.ambientHomeURL(env: baseEnvironment, fileManager: fileManager))
        self.sharedAuthWriter = sharedAuthWriter
        self.store = store
        self.homeFactory = homeFactory
        self.identityReader = identityReader
        self.workspaceResolver = workspaceResolver
        self.snapshotLoader = snapshotLoader
        self.authMaterialReader = authMaterialReader
        self.liveAuthSwapper = liveAuthSwapper
        self.activeSourceWriter = activeSourceWriter
        self.accountScopedRefresher = accountScopedRefresher
        self.baseEnvironment = baseEnvironment
        self.fileManager = fileManager
    }

    convenience init(
        settingsStore: SettingsStore,
        usageStore: UsageStore,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default)
    {
        self.init(
            store: FileManagedCodexAccountStore(fileManager: fileManager),
            homeFactory: ManagedCodexHomeFactory(fileManager: fileManager),
            identityReader: DefaultManagedCodexIdentityReader(),
            workspaceResolver: DefaultManagedCodexWorkspaceResolver(),
            snapshotLoader: SettingsStoreCodexAccountReconciliationSnapshotLoader(settingsStore: settingsStore),
            authMaterialReader: DefaultCodexAuthMaterialReader(),
            liveAuthSwapper: DefaultCodexLiveAuthSwapper(),
            activeSourceWriter: SettingsStoreCodexActiveSourceWriter(settingsStore: settingsStore),
            accountScopedRefresher: UsageStoreCodexAccountScopedRefresher(usageStore: usageStore),
            baseEnvironment: baseEnvironment,
            fileManager: fileManager)
    }

    func promoteManagedAccount(id: UUID) async throws -> CodexAccountPromotionResult {
        try await self.promote(target: .managedAccount(id))
    }

    // JONES(fleet-system-promotion): both target kinds retain shared-writer serialization.
    func promote(target: JonesCodexSystemPromotionTarget) async throws -> CodexAccountPromotionResult {
        await self.sharedAuthWriter.acquire()
        defer { self.sharedAuthWriter.release() }
        try Task.checkCancellation()
        let contextBuilder = PreparedPromotionContextBuilder(
            store: self.store,
            workspaceResolver: self.workspaceResolver,
            snapshotLoader: self.snapshotLoader,
            authMaterialReader: self.authMaterialReader,
            baseEnvironment: self.baseEnvironment,
            fileManager: self.fileManager,
            fleetAdmission: self.fleetAdmission)
        let context = try await self.preparedContext(target: target, contextBuilder: contextBuilder)

        // Fleet selection must validate and copy the canonical bytes even for the same identity.
        if case .managedAccount = target, let resultingActiveSource = self.convergedActiveSource(for: context) {
            self.activeSourceWriter.writeCodexActiveSource(resultingActiveSource)
            await self.accountScopedRefresher.refreshCodexAccountScopedState(allowDisabled: true)
            return CodexAccountPromotionResult(
                target: target,
                outcome: .convergedNoOp,
                displacedLiveDisposition: .none,
                didMutateLiveAuth: false,
                resultingActiveSource: resultingActiveSource)
        }

        guard context.target.managedAccount?.selectedWorkspaceDiffersFromAuthDefault != true else {
            throw CodexAccountPromotionError.targetManagedAccountWorkspaceDiffersFromAuthDefault
        }

        let targetAuthMaterial: PreparedAuthMaterial
        let protectedHomes: [URL]
        switch context.target {
        case let .managed(account):
            targetAuthMaterial = try self.requiredTargetAuthMaterial(from: account)
            protectedHomes = []
        case let .fleet(fleet, material):
            protectedHomes = try self.fleetAdmission.validate(fleet) + [context.live.homeURL]
            // Preparation can suspend for workspace lookup. Reject source rotation before any write.
            guard let current = try self.authMaterialReader.readAuthData(homeURL: material.homeURL),
                  current == material.rawData
            else { throw CodexAccountPromotionError.fleetTargetIdentityChanged }
            targetAuthMaterial = material
        }
        try Task.checkCancellation()
        let preservationPlan = CodexDisplacedLivePreservationPlanner().makePlan(context: context)
        let executionResult = try CodexDisplacedLivePreservationExecutor(
            store: self.store,
            homeFactory: self.homeFactory,
            authMaterialReader: self.authMaterialReader,
            fileManager: self.fileManager,
            protectedHomes: protectedHomes)
            .execute(plan: preservationPlan, context: context)
        try self.verifyPreservedLiveAuth(
            executionResult.displacedLiveDisposition,
            liveHomeState: context.live.homeState)

        do {
            try self.liveAuthSwapper.swapLiveAuthData(targetAuthMaterial.rawData, liveHomeURL: context.live.homeURL)
        } catch {
            throw CodexAccountPromotionError.liveAuthSwapFailed
        }

        self.activeSourceWriter.writeCodexActiveSource(.liveSystem)
        await self.accountScopedRefresher.refreshCodexAccountScopedState(allowDisabled: true)

        return CodexAccountPromotionResult(
            target: target,
            outcome: .promoted,
            displacedLiveDisposition: executionResult.displacedLiveDisposition,
            didMutateLiveAuth: true,
            resultingActiveSource: .liveSystem)
    }

    /// Workspace lookups suspend preparation, and Codex can save refreshed tokens meanwhile. Installing or preserving
    /// the bytes read before that would bring back a used refresh token, so prepare again from the current files.
    private func preparedContext(
        target: JonesCodexSystemPromotionTarget,
        contextBuilder: PreparedPromotionContextBuilder) async throws -> PreparedPromotionContext
    {
        for _ in 0..<Self.maximumPreparationAttempts {
            let context = try await contextBuilder.build(target: target)
            try Task.checkCancellation()
            if self.savedLoginsAreCurrent(in: context) { return context }
        }
        throw CodexAccountPromotionError.liveAuthSwapFailed
    }

    /// Fleet sources are compared by `promote`, which rejects a rotated one instead of reading it again.
    private func savedLoginsAreCurrent(in context: PreparedPromotionContext) -> Bool {
        do {
            if case let .readable(target)? = context.target.managedAccount?.homeState,
               try self.authMaterialReader.readAuthData(homeURL: target.homeURL) != target.rawData
            {
                return false
            }
            switch context.live.homeState {
            case let .readable(live), let .apiKeyOnly(live):
                return try self.authMaterialReader.readAuthData(homeURL: live.homeURL) == live.rawData
            case let .missing(homeURL):
                return try self.authMaterialReader.readAuthData(homeURL: homeURL) == nil
            case .unreadable:
                // The preservation planner already refuses to replace an unreadable live login.
                return true
            }
        } catch {
            return false
        }
    }

    nonisolated static func authFileURL(for homeURL: URL) -> URL {
        homeURL.appendingPathComponent("auth.json", isDirectory: false)
    }

    private func convergedActiveSource(for context: PreparedPromotionContext) -> CodexActiveSource? {
        guard let target = context.target.managedAccount else { return nil }
        if let liveAuthIdentity = context.live.authIdentity {
            let targetIdentity = context.target.remoteIdentity
            guard CodexIdentityMatcher.matches(
                targetIdentity.identity,
                lhsEmail: targetIdentity.email,
                liveAuthIdentity.identity,
                rhsEmail: liveAuthIdentity.email)
            else {
                return nil
            }

            if liveAuthIdentity.email != nil {
                return .liveSystem
            }

            if liveAuthIdentity.providerAccountID != nil {
                return .managedAccount(id: target.persisted.id)
            }

            return nil
        }

        guard let liveSystemAccount = context.snapshot.liveSystemAccount else {
            return nil
        }

        guard CodexIdentityMatcher.matches(
            context.snapshot.managedRemoteIdentity(for: target.persisted),
            lhsEmail: context.snapshot.runtimeEmail(for: target.persisted),
            context.snapshot.runtimeIdentity(for: liveSystemAccount),
            rhsEmail: liveSystemAccount.email)
        else {
            return nil
        }

        return .liveSystem
    }

    /// Preservation must still be intact when the swap replaces the original live credentials.
    private func verifyPreservedLiveAuth(
        _ disposition: CodexAccountPromotionResult.DisplacedLiveDisposition,
        liveHomeState: PreparedLiveHomeState) throws
    {
        guard case let .readable(liveAuthMaterial) = liveHomeState else { return }
        let preservedAccountID: UUID? = switch disposition {
        case let .alreadyManaged(id), let .imported(id): id
        case .none: nil
        }
        guard let preservedAccountID else { return }
        guard let preservedAccount = try? self.store.loadAccounts().account(id: preservedAccountID) else {
            throw CodexAccountPromotionError.displacedLiveManagedAccountConflict
        }
        let preservedHomeURL = URL(fileURLWithPath: preservedAccount.managedHomePath, isDirectory: true)
        guard (try? self.authMaterialReader.readAuthData(homeURL: preservedHomeURL)) == liveAuthMaterial.rawData else {
            throw CodexAccountPromotionError.displacedLiveManagedAccountConflict
        }
    }

    private func requiredTargetAuthMaterial(from target: PreparedStoredManagedAccount) throws -> PreparedAuthMaterial {
        switch target.homeState {
        case let .readable(authMaterial):
            guard authMaterial.authIdentity.email != nil else {
                throw CodexAccountPromotionError.targetManagedAccountAuthUnreadable
            }
            return authMaterial
        case .missing:
            throw CodexAccountPromotionError.targetManagedAccountAuthMissing
        case .unreadable:
            throw CodexAccountPromotionError.targetManagedAccountAuthUnreadable
        }
    }
}
