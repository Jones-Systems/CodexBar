import AppKit
import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
@Suite(.serialized)
struct DeferredMenuInteractionRefreshTailTests {
    @Test
    func `repeated scheduling during forced enrichment produces one deferred refresh`() async {
        let suite = "DeferredMenuInteractionRefreshTailTests-forced-tail-\(UUID().uuidString)"
        let configStore = testConfigStore(suiteName: suite)
        var config = testConfig(enabledProviders: [.codex])
        if let index = config.providers.firstIndex(where: { $0.id == .codex }) {
            config.providers[index].cookieSource = .off
        }
        do {
            let data = try configStore.encodedData(for: config)
            try FileManager.default.createDirectory(
                at: configStore.fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: configStore.fileURL)
        } catch {
            preconditionFailure("Failed to pre-seed test config: \(error)")
        }
        let settings = SettingsStore(
            userDefaults: InMemoryUserDefaults(),
            configStore: configStore,
            codexCookieStore: InMemoryCookieHeaderStore(),
            claudeCookieStore: InMemoryCookieHeaderStore(),
            tokenAccountStore: InMemoryTokenAccountStore())
        settings.providerDetectionCompleted = true
        settings.refreshFrequency = .manual
        settings.statusChecksEnabled = false
        settings.costUsageEnabled = true
        settings.openAIWebAccessEnabled = false
        settings._test_liveSystemCodexAccount = ObservedSystemCodexAccount(
            email: "fixture@example.com",
            codexHomePath: "/Users/test/.codex",
            observedAt: Date(),
            identity: .emailOnly(normalizedEmail: "fixture@example.com"))
        defer { settings._test_liveSystemCodexAccount = nil }

        let isolatedRoot = TestFixtureScratch.root
            .appendingPathComponent("codexbar-deferred-refresh-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let environment = [
            "HOME": isolatedRoot.path,
            "CODEX_HOME": isolatedRoot.appendingPathComponent(".codex", isDirectory: true).path,
        ]
        let fetcher = UsageFetcher(environment: environment)
        let store = UsageStore(
            fetcher: fetcher,
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: environment)
        if let baseSpec = store.providerSpecs[.codex] {
            store.providerSpecs[.codex] = CodexAccountScopedRefreshTests.makeCodexProviderSpec(
                baseSpec: baseSpec,
                resolveStrategies: { _ in [] })
        }
        let tokenTail = DeferredMenuRefreshTokenTailBlocker()
        var providerRefreshCount = 0
        store._test_providerRefreshOverride = { provider in
            guard provider == .codex else { return }
            providerRefreshCount += 1
        }
        store._test_codexCreditsLoaderOverride = {
            CreditsSnapshot(remaining: 25, events: [], updatedAt: Date())
        }
        store._test_tokenUsageRefreshOverride = { provider, force in
            guard provider == .codex, force else { return }
            await tokenTail.run()
        }
        defer {
            store.cancelScheduledCreditsRefresh()
            store._test_providerRefreshOverride = nil
            store._test_codexCreditsLoaderOverride = nil
            store._test_tokenUsageRefreshOverride = nil
        }

        let controller = StatusItemController(
            store: store,
            settings: settings,
            account: AccountInfo(email: nil, plan: nil),
            updater: DisabledUpdaterController(),
            preferencesSelection: PreferencesSelection(),
            statusBar: testStatusBar(),
            menuCardRenderingEnabled: false,
            menuRefreshEnabled: false)
        defer {
            controller.cancelDeferredMenuInteractionRefreshTask()
            controller.releaseStatusItemsForTesting()
        }
        var deferredRefreshCount = 0
        controller.onDeferredMenuInteractionRefreshForTesting = {
            deferredRefreshCount += 1
        }

        await store.refresh(enrichmentMode: .forcedBackground)
        let enrichmentTask = store.forcedRefreshEnrichmentTask
        let didStartTail = await tokenTail.waitUntilStarted()
        #expect(didStartTail)
        guard didStartTail else {
            store.cancelForcedRefreshEnrichment()
            await enrichmentTask?.value
            return
        }
        #expect(providerRefreshCount == 1)
        #expect(store.hasForcedRefreshEnrichmentInFlight)

        // The follow-up automatic refresh should not start another token-cost tail.
        settings.costUsageEnabled = false
        controller.deferMenuInteractionRefreshIfNeeded(providers: [.codex])
        for _ in 0..<3 {
            controller.scheduleDeferredMenuInteractionRefreshIfNeeded(delay: .zero)
            for _ in 0..<10 {
                await Task.yield()
            }
            try? await Task.sleep(for: .milliseconds(2))
        }

        #expect(deferredRefreshCount == 0)
        #expect(providerRefreshCount == 1)
        #expect(controller.deferredMenuInteractionRefreshProviders == [.codex])
        #expect(controller.deferredMenuInteractionRefreshTask != nil)

        await tokenTail.release()
        await enrichmentTask?.value
        controller.scheduleDeferredMenuInteractionRefreshIfNeeded(delay: .zero)

        let completedExactlyOnce = await Self.waitUntil {
            deferredRefreshCount == 1 &&
                providerRefreshCount == 2 &&
                !controller.deferredMenuInteractionRefreshPending
        }
        #expect(completedExactlyOnce)
        #expect(deferredRefreshCount == 1)
        #expect(providerRefreshCount == 2)
        #expect(controller.deferredMenuInteractionRefreshProviders.isEmpty)
    }

    private static func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @escaping @MainActor () -> Bool) async -> Bool
    {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }
}

private actor DeferredMenuRefreshTokenTailBlocker {
    private var started = 0
    private var released = false
    private var waiter: (id: UUID, continuation: CheckedContinuation<Void, Never>)?
    private let startedSignal = TestConditionSignal()

    func run() async {
        let id = UUID()
        self.started += 1
        self.startedSignal.advance(to: self.started)
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if self.released || Task.isCancelled {
                    continuation.resume()
                } else {
                    self.waiter = (id: id, continuation: continuation)
                }
            }
        } onCancel: {
            Task { await self.cancel(id: id) }
        }
    }

    func waitUntilStarted(timeout: Duration = .seconds(2)) async -> Bool {
        await self.startedSignal.wait(until: 1, timeout: timeout)
    }

    func release() {
        self.released = true
        self.waiter?.continuation.resume()
        self.waiter = nil
    }

    private func cancel(id: UUID) {
        guard self.waiter?.id == id else { return }
        self.waiter?.continuation.resume()
        self.waiter = nil
    }
}
