import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

/// Adapted from upstream steipete/CodexBar #4301 (4b4094042) and #4342 (885d140d9) into the Jones promotion service.
extension CodexAccountPromotionServiceTests {
    @Test(arguments: [nil, "acct-alpha"] as [String?])
    func `promotion preserves a divergent readable home matched only by legacy email`(
        liveAccountID: String?) async throws
    {
        let container = try CodexAccountPromotionTestContainer(
            suiteName: "CodexAccountPromotionServiceTests-legacy-email-readable-conflict")
        defer { container.tearDown() }

        let target = try container.createManagedAccount(
            persistedEmail: "beta@example.com",
            authAccountID: "acct-beta")
        let divergentManaged = try container.createManagedAccount(
            persistedEmail: "alpha@example.com",
            authAccountID: "acct-gamma",
            legacyRecord: true)
        try container.persistAccounts([target, divergentManaged])
        let liveAuthData = try container.writeLiveOAuthAuthFile(email: "alpha@example.com", accountID: liveAccountID)
        let divergentAuthData = try container.managedAuthData(for: divergentManaged)
        let managedHomePaths = try Set(container.managedHomeURLs().map(\.path))
        let swapper = RecordingCodexLiveAuthSwapper()

        await #expect(throws: CodexAccountPromotionError.displacedLiveManagedAccountConflict) {
            try await container.makeService(liveAuthSwapper: swapper).promoteManagedAccount(id: target.id)
        }

        let accounts = try container.loadAccounts().accounts
        let persistedDivergent = try #require(accounts.first(where: { $0.id == divergentManaged.id }))
        #expect(try container.liveAuthData() == liveAuthData)
        #expect(try container.managedAuthData(for: persistedDivergent) == divergentAuthData)
        #expect(persistedDivergent.effectiveWorkspaceAccountID == nil)
        #expect(accounts.count == 2)
        #expect(swapper.swapCallCount == 0)
        #expect(try Set(container.managedHomeURLs().map(\.path)) == managedHomePaths)
    }

    @Test
    func `promotion repairs a provider keyed destination while preserving a divergent legacy home`() async throws {
        let container = try CodexAccountPromotionTestContainer(
            suiteName: "CodexAccountPromotionServiceTests-provider-repair-preserves-legacy")
        defer { container.tearDown() }

        let target = try container.createManagedAccount(
            persistedEmail: "beta@example.com",
            authAccountID: "acct-beta")
        let providerBacked = try container.createManagedAccount(
            persistedEmail: "alpha@example.com",
            authAccountID: "acct-alpha",
            writeAuthFile: false)
        let divergentManaged = try container.createManagedAccount(
            persistedEmail: "alpha@example.com",
            authAccountID: "acct-gamma",
            legacyRecord: true)
        try container.persistAccounts([target, providerBacked, divergentManaged])
        let liveAuthData = try container.writeLiveOAuthAuthFile(
            email: "alpha@example.com",
            accountID: "acct-alpha")
        let divergentAuthData = try container.managedAuthData(for: divergentManaged)
        let managedHomePaths = try Set(container.managedHomeURLs().map(\.path))
        let swapper = RecordingCodexLiveAuthSwapper()

        let result = try await container.makeService(liveAuthSwapper: swapper)
            .promoteManagedAccount(id: target.id)

        #expect(result.displacedLiveDisposition == .alreadyManaged(managedAccountID: providerBacked.id))
        let accounts = try container.loadAccounts().accounts
        let repaired = try #require(accounts.first(where: { $0.id == providerBacked.id }))
        let persistedDivergent = try #require(accounts.first(where: { $0.id == divergentManaged.id }))
        let persistedTarget = try #require(accounts.first(where: { $0.id == target.id }))
        #expect(accounts.count == 3)
        #expect(repaired.managedHomePath == providerBacked.managedHomePath)
        #expect(repaired.authFingerprint == CodexAuthFingerprint.fingerprint(data: liveAuthData))
        #expect(try container.managedAuthData(for: repaired) == liveAuthData)
        #expect(persistedDivergent.effectiveWorkspaceAccountID == nil)
        #expect(try container.managedAuthData(for: persistedDivergent) == divergentAuthData)
        #expect(try container.liveAuthData() == container.managedAuthData(for: persistedTarget))
        #expect(swapper.swapCallCount == 1)
        #expect(try Set(container.managedHomeURLs().map(\.path)) == managedHomePaths)
    }

    @Test(arguments: [false, true])
    func `preserved live copy is reverified before the swap removes the original`(importNew: Bool) async throws {
        let container = try CodexAccountPromotionTestContainer(suiteName: "promotion-preserved-clobbered")
        defer { container.tearDown() }
        let target = try container.createManagedAccount(
            persistedEmail: "target@example.com", authAccountID: "acct-target")
        let destination = try container.createManagedAccount(
            persistedEmail: "original@example.com", authAccountID: "acct-original")
        try container.persistAccounts(importNew ? [target] : [destination, target])
        let originalLive = try container.writeLiveOAuthAuthFile(
            email: "original@example.com", accountID: "acct-original")
        let foreignAuthData = try container.managedAuthData(for: target)
        let destinationHome = URL(fileURLWithPath: destination.managedHomePath, isDirectory: true)
        if importNew { try FileManager.default.removeItem(at: destinationHome) }
        let swapper = RecordingCodexLiveAuthSwapper()
        // An external writer replaces the preserved copy after preservation commits and before the live swap.
        let service = container.makeService(
            store: ClobberingAfterCommitManagedCodexAccountStore(
                base: container.fileStore,
                victimHomePath: destination.managedHomePath,
                replacementData: foreignAuthData),
            homeFactory: FixedManagedHomeFactory(base: container.homeFactory, stagedHomeURL: destinationHome),
            liveAuthSwapper: swapper)

        await #expect(throws: CodexAccountPromotionError.displacedLiveManagedAccountConflict) {
            try await service.promoteManagedAccount(id: target.id)
        }
        #expect(swapper.swapCallCount == 0)
        #expect(try container.liveAuthData() == originalLive)
        #expect(try container.managedAuthData(for: destination) == foreignAuthData)
    }
}

/// After the first account-store commit, the next load models an external writer replacing one managed home.
private final class ClobberingAfterCommitManagedCodexAccountStore: ManagedCodexAccountStoring,
    @unchecked Sendable
{
    let base: any ManagedCodexAccountStoring
    let victimHomePath: String
    let replacementData: Data
    private var didCommit = false
    private var didClobber = false

    init(base: any ManagedCodexAccountStoring, victimHomePath: String, replacementData: Data) {
        self.base = base
        self.victimHomePath = victimHomePath
        self.replacementData = replacementData
    }

    func loadAccounts() throws -> ManagedCodexAccountSet {
        if self.didCommit, self.didClobber == false {
            self.didClobber = true
            try self.replacementData.write(
                to: CodexAuthFingerprint.authFileURL(homePath: self.victimHomePath),
                options: .atomic)
        }
        return try self.base.loadAccounts()
    }

    func storeAccounts(_ accounts: ManagedCodexAccountSet) throws {
        try self.base.storeAccounts(accounts)
        self.didCommit = true
    }

    func ensureFileExists() throws -> URL {
        try self.base.ensureFileExists()
    }
}
