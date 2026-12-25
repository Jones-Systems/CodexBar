import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

/// Codex saves refreshed tokens to `auth.json` on its own schedule, including while an account switch waits for a
/// workspace lookup. All logins here are made up.
@Suite(.serialized, CodexCredentialFixtures())
@MainActor
struct CodexAccountPromotionRotationTests {
    @Test
    func `a target login refreshed during preparation is the one installed`() async throws {
        let container = try CodexAccountPromotionTestContainer(suiteName: "promotion-target-rotation")
        defer { container.tearDown() }
        let target = try container.createManagedAccount(
            persistedEmail: "target@example.com", authAccountID: "acct-target")
        try container.persistAccounts([target])
        let staleTarget = try container.managedAuthData(for: target)
        let freshTarget = try Self.rotated(staleTarget, refreshToken: "refresh-target-2")
        let service = container.makeService(workspaceResolver: RotatingWorkspaceResolver(
            homePath: target.managedHomePath, rotations: [freshTarget]))

        let result = try await service.promoteManagedAccount(id: target.id)

        #expect(result.outcome == .promoted)
        #expect(try container.managedAuthData(for: target) == freshTarget)
        #expect(try container.liveAuthData() == freshTarget)
    }

    @Test
    func `a live login refreshed during preparation is the one preserved`() async throws {
        let container = try CodexAccountPromotionTestContainer(suiteName: "promotion-live-rotation")
        defer { container.tearDown() }
        let target = try container.createManagedAccount(
            persistedEmail: "target@example.com", authAccountID: "acct-target")
        try container.persistAccounts([target])
        let targetAuth = try container.managedAuthData(for: target)
        let staleLive = try container.writeLiveOAuthAuthFile(email: "live@example.com", accountID: "acct-live")
        let freshLive = try Self.rotated(staleLive, refreshToken: "refresh-live-2")
        let service = container.makeService(workspaceResolver: RotatingWorkspaceResolver(
            homePath: container.liveHomeURL.path, rotations: [freshLive]))

        _ = try await service.promoteManagedAccount(id: target.id)

        let accounts = try container.loadAccounts().accounts
        let preserved = try #require(accounts.first { $0.email == "live@example.com" })
        #expect(accounts.count == 2)
        #expect(try container.managedAuthData(for: preserved) == freshLive)
        #expect(preserved.authFingerprint == CodexAuthFingerprint.fingerprint(data: freshLive))
        #expect(try container.liveAuthData() == targetAuth)
    }

    @Test
    func `a live login that keeps changing is left alone`() async throws {
        let container = try CodexAccountPromotionTestContainer(suiteName: "promotion-constant-rotation")
        defer { container.tearDown() }
        let target = try container.createManagedAccount(
            persistedEmail: "target@example.com", authAccountID: "acct-target")
        try container.persistAccounts([target])
        let firstLive = try container.writeLiveOAuthAuthFile(email: "live@example.com", accountID: "acct-live")
        let rotations = try (2...10).map { try Self.rotated(firstLive, refreshToken: "refresh-live-\($0)") }
        let swapper = RecordingCodexLiveAuthSwapper()
        let service = container.makeService(
            liveAuthSwapper: swapper,
            workspaceResolver: RotatingWorkspaceResolver(
                homePath: container.liveHomeURL.path, rotations: rotations))

        await #expect(throws: CodexAccountPromotionError.liveAuthSwapFailed) {
            try await service.promoteManagedAccount(id: target.id)
        }

        let liveAuth = try container.liveAuthData()
        #expect(rotations.contains { $0 == liveAuth })
        #expect(swapper.swapCallCount == 0)
        let accounts = try container.loadAccounts().accounts
        #expect(accounts.map(\.id) == [target.id])
    }

    private static func rotated(_ data: Data, refreshToken: String) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data)
        var json = try #require(object as? [String: Any])
        var tokens = try #require(json["tokens"] as? [String: Any])
        tokens["refreshToken"] = refreshToken
        json["tokens"] = tokens
        json["last_refresh"] = "2026-04-06T00:00:00Z"
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
    }
}

/// Saves the next rotated login into one home each time that home's workspace is looked up.
private final class RotatingWorkspaceResolver: ManagedCodexWorkspaceResolving, @unchecked Sendable {
    private let homePath: String
    private var rotations: [Data]

    init(homePath: String, rotations: [Data]) {
        self.homePath = homePath
        self.rotations = rotations
    }

    func resolveWorkspaceIdentity(
        homePath: String,
        providerAccountID _: String) async -> CodexOpenAIWorkspaceIdentity?
    {
        guard homePath == self.homePath, !self.rotations.isEmpty else { return nil }
        let rotation = self.rotations.removeFirst()
        do {
            try rotation.write(to: CodexAuthFingerprint.authFileURL(homePath: homePath), options: .atomic)
        } catch {
            Issue.record(error)
        }
        return nil
    }
}
