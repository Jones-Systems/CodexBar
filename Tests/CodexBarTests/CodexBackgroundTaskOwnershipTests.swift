import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

/// Adapted from steipete/CodexBar #3775 (8971410f9): only the task that owns a background handle may clear it.
extension CodexBackgroundRefreshCoalescingTests {
    @Test
    func `cancelled credits cleanup preserves its same account replacement`() async throws {
        let settings = try self.makeSettingsStore(suite: "CodexBackgroundRefreshCoalescingTests-replacement")
        let account = try Self.installManagedAccount(email: "managed@example.com", settings: settings)
        defer { try? FileManager.default.removeItem(atPath: account.managedHomePath) }
        let store = self.makeStore(settings: settings)
        let blocker = BlockingCreditsLoader()
        store._test_codexCreditsLoaderOverride = { try await blocker.awaitResult() }

        store.scheduleCreditsRefreshIfNeeded()
        guard await blocker.waitUntilStartedWithin(count: 1) else {
            Issue.record("First credits refresh did not start")
            await self.cancelCreditsWork(store: store, blocker: blocker, tasks: [])
            return
        }
        let first = store.creditsRefreshTask
        let accountKey = store.creditsRefreshTaskKey
        #expect(first != nil)
        #expect(accountKey != nil)
        store.cancelScheduledCreditsRefresh()
        store.scheduleCreditsRefreshIfNeeded()
        guard await blocker.waitUntilStartedWithin(count: 2) else {
            Issue.record("Replacement credits refresh did not start")
            await self.cancelCreditsWork(store: store, blocker: blocker, tasks: [first].compactMap(\.self))
            return
        }
        let replacement = store.creditsRefreshTask
        #expect(replacement != nil)
        #expect(store.creditsRefreshTaskKey == accountKey)
        await blocker.resumeNext(with: .success(CreditsSnapshot(remaining: 10, events: [], updatedAt: Date())))
        await first?.value

        // The retired task finished for the same account key; it must not clear the replacement's handle.
        #expect(store.creditsRefreshTask == replacement)
        #expect(store.creditsRefreshTaskKey == accountKey)
        // The replacement still coalesces a same-account schedule instead of starting a third load.
        store.scheduleCreditsRefreshIfNeeded()
        #expect(store.creditsRefreshTask == replacement)
        #expect(await blocker.startedCount() == 2)

        await self.cancelCreditsWork(store: store, blocker: blocker, tasks: [replacement].compactMap(\.self))
        #expect(store.creditsRefreshTask == nil)
        #expect(store.creditsRefreshTaskKey == nil)
    }

    @Test
    func `retired credits task for another fleet account cannot clear the new account handle`() async throws {
        let settings = try self.makeSettingsStore(suite: "CodexBackgroundRefreshCoalescingTests-fleet-switch")
        let alpha = try Self.installManagedAccount(email: "alpha@example.com", settings: settings)
        defer { try? FileManager.default.removeItem(atPath: alpha.managedHomePath) }
        let store = self.makeStore(settings: settings)
        let blocker = BlockingCreditsLoader()
        store._test_codexCreditsLoaderOverride = { try await blocker.awaitResult() }

        store.scheduleCreditsRefreshIfNeeded()
        guard await blocker.waitUntilStartedWithin(count: 1) else {
            Issue.record("Alpha credits refresh did not start")
            await self.cancelCreditsWork(store: store, blocker: blocker, tasks: [])
            return
        }
        let alphaTask = store.creditsRefreshTask
        let alphaKey = store.creditsRefreshTaskKey

        // Switching the active fleet account replaces the in-flight credits task with a differently keyed one.
        let beta = try Self.installManagedAccount(email: "beta@example.com", settings: settings)
        defer { try? FileManager.default.removeItem(atPath: beta.managedHomePath) }
        store.scheduleCreditsRefreshIfNeeded()
        guard await blocker.waitUntilStartedWithin(count: 2) else {
            Issue.record("Beta credits refresh did not start")
            await self.cancelCreditsWork(store: store, blocker: blocker, tasks: [alphaTask].compactMap(\.self))
            return
        }
        let betaTask = store.creditsRefreshTask
        let betaKey = store.creditsRefreshTaskKey
        #expect(alphaTask?.isCancelled == true)
        #expect(betaKey != nil)
        #expect(betaKey != alphaKey)

        await blocker.resumeNext(with: .success(CreditsSnapshot(remaining: 10, events: [], updatedAt: Date())))
        await alphaTask?.value

        #expect(store.creditsRefreshTask == betaTask)
        #expect(store.creditsRefreshTaskKey == betaKey)

        await self.cancelCreditsWork(store: store, blocker: blocker, tasks: [betaTask].compactMap(\.self))
        #expect(store.creditsRefreshTask == nil)
        #expect(store.creditsRefreshTaskKey == nil)
    }
}
