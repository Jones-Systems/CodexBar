import CodexBarCore
import CryptoKit
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct CodexResetCreditExpiryNotifierTests {
    @Test
    func `posts one bounded summary without persisting or logging raw credit IDs`() throws {
        let suite = "CodexResetCreditExpiryNotifierTests-\(UUID().uuidString)"
        let defaults = try #require(ScratchUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_781_726_400)
        let rawID = "private-provider-credit-id"
        var posts: [(prefix: String, title: String, body: String)] = []
        let notifier = CodexResetCreditExpiryNotifier(userDefaults: defaults) { prefix, title, body in
            posts.append((prefix, title, body))
        }
        let snapshot = CodexRateLimitResetCreditsSnapshot(
            credits: [
                Self.credit(id: rawID, expiresAt: now.addingTimeInterval(86400)),
                Self.credit(id: "no-expiry-private-id", expiresAt: nil),
            ],
            availableCount: 2,
            updatedAt: now)

        notifier.postExpiringCreditsIfNeeded(snapshot: snapshot, resetStyle: .countdown, now: now)
        notifier.postExpiringCreditsIfNeeded(snapshot: snapshot, resetStyle: .countdown, now: now)

        #expect(posts.count == 1)
        #expect(posts[0].prefix == CodexResetCreditExpiryNotifier.notificationPrefix)
        #expect(posts[0].title == "Limit Reset Credits")
        #expect(posts[0].body == "1. Expires in 1d")
        #expect(!posts[0].prefix.contains(rawID))
        #expect(!posts[0].body.contains(rawID))
        let fingerprints = try #require(defaults.stringArray(
            forKey: CodexResetCreditExpiryNotifier.summaryFingerprintsKey))
        let fingerprint = try #require(fingerprints.first)
        #expect(fingerprints.count == 1)
        #expect(fingerprint.count == 64)
        #expect(!fingerprint.contains(rawID))
    }

    @Test
    func `switching account inventories does not repeat either notification`() throws {
        let suite = "CodexResetCreditExpiryNotifierAccountTests-\(UUID().uuidString)"
        let defaults = try #require(ScratchUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_781_726_400)
        var postCount = 0
        let notifier = CodexResetCreditExpiryNotifier(userDefaults: defaults) { _, _, _ in
            postCount += 1
        }
        let firstAccount = CodexRateLimitResetCreditsSnapshot(
            credits: [Self.credit(id: "first-account-credit", expiresAt: now.addingTimeInterval(86400))],
            availableCount: 1,
            updatedAt: now)
        let secondAccount = CodexRateLimitResetCreditsSnapshot(
            credits: [Self.credit(id: "second-account-credit", expiresAt: now.addingTimeInterval(172_800))],
            availableCount: 1,
            updatedAt: now)

        notifier.postExpiringCreditsIfNeeded(snapshot: firstAccount, resetStyle: .countdown, now: now)
        notifier.postExpiringCreditsIfNeeded(snapshot: secondAccount, resetStyle: .countdown, now: now)
        notifier.postExpiringCreditsIfNeeded(snapshot: firstAccount, resetStyle: .countdown, now: now)
        notifier.postExpiringCreditsIfNeeded(snapshot: secondAccount, resetStyle: .countdown, now: now)

        #expect(postCount == 2)
        #expect(defaults.stringArray(forKey: CodexResetCreditExpiryNotifier.summaryFingerprintsKey)?.count == 2)
    }

    @Test
    func `using or losing one credit does not announce the remaining ones again`() throws {
        let suite = "CodexResetCreditExpiryNotifierRemainingTests-\(UUID().uuidString)"
        let defaults = try #require(ScratchUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_781_726_400)
        var bodies: [String] = []
        let notifier = CodexResetCreditExpiryNotifier(userDefaults: defaults) { _, _, body in
            bodies.append(body)
        }
        let first = Self.credit(id: "first", expiresAt: now.addingTimeInterval(86400))
        let second = Self.credit(id: "second", expiresAt: now.addingTimeInterval(172_800))
        let third = Self.credit(id: "third", expiresAt: now.addingTimeInterval(216_000))
        func observe(_ credits: [CodexRateLimitResetCredit], at date: Date) {
            notifier.postExpiringCreditsIfNeeded(
                snapshot: CodexRateLimitResetCreditsSnapshot(
                    credits: credits,
                    availableCount: credits.count,
                    updatedAt: date),
                resetStyle: .countdown,
                now: date)
        }

        observe([first, second], at: now)
        #expect(bodies.count == 1)

        // The first credit is used.
        observe([second], at: now.addingTimeInterval(3600))
        #expect(bodies.count == 1)

        // The first credit is still listed after it expires.
        observe([first, second], at: now.addingTimeInterval(90000))
        #expect(bodies.count == 1)

        // A credit that was never announced still gets its alert.
        observe([second, third], at: now.addingTimeInterval(90000))
        #expect(bodies.count == 2)
    }

    @Test
    func `credits announced by an earlier version are not announced again after one is used`() throws {
        let suite = "CodexResetCreditExpiryNotifierUpgradeTests-\(UUID().uuidString)"
        let defaults = try #require(ScratchUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_781_726_400)
        var postCount = 0
        let notifier = CodexResetCreditExpiryNotifier(userDefaults: defaults) { _, _, _ in
            postCount += 1
        }
        let credits = [
            Self.credit(id: "first", expiresAt: now.addingTimeInterval(86400)),
            Self.credit(id: "second", expiresAt: now.addingTimeInterval(172_800)),
        ]
        // Earlier versions stored one SHA-256 for the whole list.
        let material = credits
            .map { "\($0.id)\u{1f}\($0.expiresAt?.timeIntervalSince1970 ?? 0)" }
            .joined(separator: "\u{1e}")
        let digest = SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
        defaults.set([digest], forKey: CodexResetCreditExpiryNotifier.summaryFingerprintsKey)

        for remaining in [credits, [credits[1]]] {
            notifier.postExpiringCreditsIfNeeded(
                snapshot: CodexRateLimitResetCreditsSnapshot(
                    credits: remaining,
                    availableCount: remaining.count,
                    updatedAt: now),
                resetStyle: .countdown,
                now: now)
        }

        #expect(postCount == 0)
    }

    @Test
    func `no-expiry inventory does not trigger an expiry notification`() throws {
        let suite = "CodexResetCreditExpiryNotifierNoExpiryTests-\(UUID().uuidString)"
        let defaults = try #require(ScratchUserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_781_726_400)
        var postCount = 0
        let notifier = CodexResetCreditExpiryNotifier(userDefaults: defaults) { _, _, _ in
            postCount += 1
        }

        notifier.postExpiringCreditsIfNeeded(
            snapshot: CodexRateLimitResetCreditsSnapshot(
                credits: [Self.credit(id: "no-expiry", expiresAt: nil)],
                availableCount: 1,
                updatedAt: now),
            resetStyle: .countdown,
            now: now)

        #expect(postCount == 0)
        #expect(defaults.stringArray(forKey: CodexResetCreditExpiryNotifier.summaryFingerprintsKey) == nil)
    }

    private static func credit(id: String, expiresAt: Date?) -> CodexRateLimitResetCredit {
        CodexRateLimitResetCredit(
            id: id,
            resetType: "codex_rate_limits",
            status: .available,
            grantedAt: Date(timeIntervalSince1970: 1_781_700_000),
            expiresAt: expiresAt,
            redeemStartedAt: nil,
            redeemedAt: nil,
            title: nil,
            description: nil)
    }
}
