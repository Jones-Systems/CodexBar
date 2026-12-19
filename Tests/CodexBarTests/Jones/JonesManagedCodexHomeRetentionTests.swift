import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

/// JONES(managed-home-retention): managed-account replacement and removal never delete a home that another saved
/// record, an Authfleet alias, a profile home, or the System Account still references.
@Suite(.serialized, CodexCredentialFixtures())
@MainActor
struct JonesManagedCodexHomeRetentionTests {
    enum AliasKind: CaseIterable, Sendable {
        case protectedFleetHome, savedAliasRecord
    }

    @Test(arguments: AliasKind.allCases)
    func `same email replacement keeps a legacy home shared with a fleet alias`(_ kind: AliasKind) async throws {
        let root = CodexCredentialFixtures.root
        let legacyHome = root.appendingPathComponent("managed/legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyHome, withIntermediateDirectories: true)
        let sessionMarker = legacyHome.appendingPathComponent("sessions.marker")
        try Data("fleet-session".utf8).write(to: sessionMarker)
        let alias = root.appendingPathComponent(".codex-t3/jace", isDirectory: true)
        try FileManager.default.createDirectory(
            at: alias.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: legacyHome)

        let legacy = Self.account(email: "shared@example.com", home: legacyHome)
        var accounts = [legacy]
        if kind == .savedAliasRecord {
            accounts.append(Self.account(email: "fleet@example.com", workspace: "acct-fleet", home: alias))
        }
        let store = try Self.store(root: root, accounts: accounts)
        let service = Self.service(
            store: store,
            root: root,
            identities: [.init(identity: .providerAccount(id: "acct-shared"), email: "shared@example.com", plan: nil)],
            protectedHomePaths: kind == .protectedFleetHome ? [alias.path] : [])

        let added = try await service.authenticateManagedAccount()

        let saved = try store.loadAccounts().accounts
        // Missing legacy credentials keep the existing reconciliation: the row converges onto the new login.
        #expect(added.id == legacy.id)
        #expect(saved.count == accounts.count)
        #expect(saved.first { $0.id == legacy.id }?.managedHomePath == added.managedHomePath)
        #expect(try Data(contentsOf: sessionMarker) == Data("fleet-session".utf8))
        #expect(FileManager.default.fileExists(atPath: added.managedHomePath))
    }

    @Test
    func `removal keeps homes referenced through a fleet alias, the System Account, or a profile home`() async throws {
        let root = CodexCredentialFixtures.root
        let systemHome = root.appendingPathComponent("managed/system", isDirectory: true)
        let profileHome = root.appendingPathComponent("managed/profile", isDirectory: true)
        let ownHome = root.appendingPathComponent("managed/own", isDirectory: true)
        for home in [systemHome, profileHome, ownHome] {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        }
        let systemAccount = Self.account(email: "system@example.com", workspace: "acct-system", home: systemHome)
        let profileAccount = Self.account(email: "profile@example.com", workspace: "acct-profile", home: profileHome)
        let ownAccount = Self.account(email: "own@example.com", workspace: "acct-own", home: ownHome)
        let store = try Self.store(root: root, accounts: [systemAccount, profileAccount, ownAccount])
        let service = Self.service(
            store: store,
            root: root,
            identities: [],
            protectedHomePaths: [systemHome.path, profileHome.path + "/"])

        for account in [systemAccount, profileAccount, ownAccount] {
            try await service.removeManagedAccount(id: account.id)
        }

        #expect(try store.loadAccounts().accounts.isEmpty)
        #expect(FileManager.default.fileExists(atPath: systemHome.path))
        #expect(FileManager.default.fileExists(atPath: profileHome.path))
        #expect(FileManager.default.fileExists(atPath: ownHome.path) == false)
    }

    @Test
    func `System home discovery names only homes inside the credential boundary`() {
        let root = CodexCredentialFixtures.root
        let fixtureSystemHome = root.appendingPathComponent("system", isDirectory: true)
        let outsideSystemHome = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)

        #expect(JonesManagedCodexHomeRetention.systemHomePaths(environments: [
            ["CODEX_HOME": fixtureSystemHome.path],
            ["CODEX_HOME": outsideSystemHome.path],
        ]) == [fixtureSystemHome.path])
    }

    @Test
    func `same email workspaces keep each saved workspace home across reauthentication`() async throws {
        let root = CodexCredentialFixtures.root
        let legacyHome = root.appendingPathComponent("managed/legacy-a", isDirectory: true)
        let workspaceBHome = root.appendingPathComponent("managed/workspace-b", isDirectory: true)
        try Self.saveCredentials(home: legacyHome, workspace: "acct-a")
        try Self.saveCredentials(home: workspaceBHome, workspace: "acct-b")
        let legacyAuth = try Data(contentsOf: legacyHome.appendingPathComponent("auth.json"))
        let legacy = Self.account(email: "shared@example.com", home: legacyHome)
        let workspaceB = Self.account(email: "shared@example.com", workspace: "acct-b", home: workspaceBHome)
        let store = try Self.store(root: root, accounts: [legacy, workspaceB])
        let service = Self.service(
            store: store,
            root: root,
            identities: [
                .init(identity: .providerAccount(id: "acct-b"), email: "shared@example.com", plan: nil),
                .init(identity: .providerAccount(id: "acct-a"), email: "shared@example.com", plan: nil),
            ],
            protectedHomePaths: [])

        let reauthenticatedB = try await service.authenticateManagedAccount(existingAccountID: workspaceB.id)

        // Reauthenticating workspace B replaces only B; the legacy row's saved credentials name workspace A.
        var saved = try store.loadAccounts()
        #expect(reauthenticatedB.id == workspaceB.id)
        #expect(saved.accounts.count == 2)
        #expect(saved.account(id: legacy.id)?.managedHomePath == legacyHome.path)
        #expect(try Data(contentsOf: legacyHome.appendingPathComponent("auth.json")) == legacyAuth)
        #expect(FileManager.default.fileExists(atPath: workspaceBHome.path) == false)

        let reauthenticatedA = try await service.authenticateManagedAccount()

        // A login for workspace A may then converge the legacy row, whose saved credentials agree.
        saved = try store.loadAccounts()
        #expect(reauthenticatedA.id == legacy.id)
        #expect(saved.accounts.count == 2)
        #expect(saved.account(id: legacy.id)?.effectiveWorkspaceAccountID == "acct-a")
        #expect(saved.account(id: workspaceB.id)?.managedHomePath == reauthenticatedB.managedHomePath)
        #expect(FileManager.default.fileExists(atPath: legacyHome.path) == false)
    }

    @Test
    func `registry that becomes unreadable during login deletes no saved home`() async throws {
        let root = CodexCredentialFixtures.root
        let legacyHome = root.appendingPathComponent("managed/legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyHome, withIntermediateDirectories: true)
        let legacy = Self.account(email: "shared@example.com", home: legacyHome)
        let store = JonesUnreadableAfterFirstLoadStore(accounts: [legacy])
        let homes = JonesRecordingHomeFactory(root: root.appendingPathComponent("managed"))
        let service = ManagedCodexAccountService(
            store: store,
            homeFactory: homes,
            loginRunner: JonesSuccessfulLoginRunner(),
            identityReader: JonesQueuedIdentityReader([
                .init(identity: .providerAccount(id: "acct-shared"), email: "shared@example.com", plan: nil),
            ]),
            workspaceResolver: JonesEmptyWorkspaceResolver(),
            protectedHomePaths: { [] })

        await #expect(throws: JonesUnreadableAfterFirstLoadStore.Failure.unreadable) {
            try await service.authenticateManagedAccount(existingAccountID: legacy.id)
        }

        #expect(store.storeCount == 0)
        #expect(FileManager.default.fileExists(atPath: legacyHome.path))
        let stagedHome = try #require(homes.madeHomes.first)
        #expect(FileManager.default.fileExists(atPath: stagedHome.path) == false)
    }

    private static func account(email: String, workspace: String? = nil, home: URL) -> ManagedCodexAccount {
        ManagedCodexAccount(
            id: UUID(),
            email: email,
            providerAccountID: workspace,
            workspaceAccountID: workspace,
            managedHomePath: home.path,
            createdAt: 1,
            updatedAt: 1,
            lastAuthenticatedAt: 1)
    }

    private static func store(root: URL, accounts: [ManagedCodexAccount]) throws -> FileManagedCodexAccountStore {
        let store = FileManagedCodexAccountStore(fileURL: root.appendingPathComponent("managed-accounts.json"))
        try store.storeAccounts(ManagedCodexAccountSet(
            version: FileManagedCodexAccountStore.currentVersion,
            accounts: accounts))
        return store
    }

    private static func service(
        store: any ManagedCodexAccountStoring,
        root: URL,
        identities: [CodexAuthBackedAccount],
        protectedHomePaths: [String]) -> ManagedCodexAccountService
    {
        ManagedCodexAccountService(
            store: store,
            homeFactory: JonesRecordingHomeFactory(root: root.appendingPathComponent("managed")),
            loginRunner: JonesSuccessfulLoginRunner(),
            identityReader: JonesQueuedIdentityReader(identities),
            workspaceResolver: JonesEmptyWorkspaceResolver(),
            protectedHomePaths: { protectedHomePaths })
    }

    private static func saveCredentials(home: URL, workspace: String) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try CodexOAuthCredentialsStore.save(
            CodexOAuthCredentials(
                accessToken: "synthetic-access-\(workspace)",
                refreshToken: "synthetic-refresh-\(workspace)",
                idToken: nil,
                accountId: workspace,
                lastRefresh: nil),
            env: ["CODEX_HOME": home.path])
    }
}

private final class JonesRecordingHomeFactory: ManagedCodexHomeProducing, @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    private var homes: [URL] = []

    init(root: URL) {
        self.root = root
    }

    var madeHomes: [URL] {
        self.lock.withLock { self.homes }
    }

    func makeHomeURL() -> URL {
        let home = self.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.lock.withLock { self.homes.append(home) }
        return home
    }

    func validateManagedHomeForDeletion(_ url: URL) throws {
        try ManagedCodexHomeFactory(root: self.root).validateManagedHomeForDeletion(url)
    }
}

private struct JonesSuccessfulLoginRunner: ManagedCodexLoginRunning {
    func run(homePath _: String, timeout _: TimeInterval) async -> CodexLoginRunner.Result {
        CodexLoginRunner.Result(outcome: .success, output: "synthetic login")
    }
}

private final class JonesQueuedIdentityReader: ManagedCodexIdentityReading, @unchecked Sendable {
    private let lock = NSLock()
    private var identities: [CodexAuthBackedAccount]

    init(_ identities: [CodexAuthBackedAccount]) {
        self.identities = identities
    }

    func loadAccountIdentity(homePath _: String) throws -> CodexAuthBackedAccount {
        self.lock.withLock {
            self.identities.isEmpty
                ? CodexAuthBackedAccount(identity: .unresolved, email: nil, plan: nil)
                : self.identities.removeFirst()
        }
    }
}

private struct JonesEmptyWorkspaceResolver: ManagedCodexWorkspaceResolving {
    func resolveWorkspaceIdentity(homePath _: String, providerAccountID _: String) async
        -> CodexOpenAIWorkspaceIdentity?
    {
        nil
    }
}

private final class JonesUnreadableAfterFirstLoadStore: ManagedCodexAccountStoring, @unchecked Sendable {
    enum Failure: Error, Equatable {
        case unreadable
    }

    private let lock = NSLock()
    private let accounts: [ManagedCodexAccount]
    private var loads = 0
    private var stores = 0

    init(accounts: [ManagedCodexAccount]) {
        self.accounts = accounts
    }

    var storeCount: Int {
        self.lock.withLock { self.stores }
    }

    func loadAccounts() throws -> ManagedCodexAccountSet {
        try self.lock.withLock {
            self.loads += 1
            guard self.loads == 1 else { throw Failure.unreadable }
            return ManagedCodexAccountSet(version: FileManagedCodexAccountStore.currentVersion, accounts: self.accounts)
        }
    }

    func storeAccounts(_: ManagedCodexAccountSet) throws {
        self.lock.withLock { self.stores += 1 }
    }

    func ensureFileExists() throws -> URL {
        TestFixtureScratch.root.appendingPathComponent(UUID().uuidString)
    }
}
