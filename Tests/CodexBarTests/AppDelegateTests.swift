import AppKit
import CodexBarCore
import os.lock
import Testing
@testable import CodexBar

@MainActor
struct AppDelegateTests {
    @Test
    func `refuses the untitled window macOS would fill with the empty Settings scene`() {
        _ = NSApplication.shared
        let appDelegate = AppDelegate()

        #expect(appDelegate.applicationShouldOpenUntitledFile(NSApplication.shared) == false)
    }

    @Test
    func `builds status controller after launch`() throws {
        let appDelegate = AppDelegate()
        var factoryCalls = 0
        var ttyShutdowns = 0
        let dummyStatusController = DummyStatusController()
        let managedCodexAccountCoordinator = ManagedCodexAccountCoordinator()

        let settings = testSettingsStore(suiteName: "AppDelegateTests")
        let configStore = settings.configStore
        let store = UsageStore(
            fetcher: UsageFetcher(environment: [:]),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing,
            environmentBase: [:])
        let account = AccountInfo(email: nil, plan: nil)
        let promotionCoordinator = CodexAccountPromotionCoordinator(
            settingsStore: settings,
            usageStore: store,
            managedAccountCoordinator: managedCodexAccountCoordinator)
        appDelegate.terminateActiveProcessesForAppShutdown = {
            ttyShutdowns += 1
        }

        // Install a test factory that records invocations without touching NSStatusBar.
        StatusItemController.factory = { _, _, _, _, _, receivedManagedCoordinator, receivedPromotionCoordinator in
            factoryCalls += 1
            #expect(receivedManagedCoordinator === managedCodexAccountCoordinator)
            #expect(receivedPromotionCoordinator === promotionCoordinator)
            return dummyStatusController
        }
        defer { StatusItemController.factory = StatusItemController.defaultFactory }

        // configure should not eagerly construct the status controller
        appDelegate.configure(.init(
            store: store,
            settings: settings,
            account: account,
            selection: PreferencesSelection(),
            managedCodexAccountCoordinator: managedCodexAccountCoordinator,
            codexAccountPromotionCoordinator: promotionCoordinator))
        #expect(factoryCalls == 0)

        // construction happens once after launch
        appDelegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        #expect(factoryCalls == 1)
        #expect(dummyStatusController.didSetSettingsOpenHandler)

        // idempotent on subsequent calls
        appDelegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        #expect(factoryCalls == 1)

        // a settings change still waiting out the save delay must reach disk before the app exits
        try configStore.deleteIfPresent()
        settings.persistConfigAfterDelay()

        // production termination should ask the status controller to detach AppKit status/menu state
        appDelegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        #expect(dummyStatusController.shutdowns == 1)
        #expect(ttyShutdowns == 1)
        #expect(FileManager.default.fileExists(atPath: configStore.fileURL.path))
    }

    @Test(arguments: ConfigSave.allCases)
    func `newest settings write wins over an in flight delayed write`(save: ConfigSave) async throws {
        let fileURL = TestFixtureScratch.root.appendingPathComponent("settings-write-\(UUID().uuidString).json")
        let gate = ConfigWriteGate(fileURL: fileURL)
        let configStore = CodexBarConfigStore(fileURL: fileURL, fileManager: gate)
        try configStore.save(testConfigWithAllProvidersDisabled())
        let settings = SettingsStore(
            userDefaults: InMemoryUserDefaults(),
            configStore: configStore,
            codexCookieStore: InMemoryCookieHeaderStore(),
            claudeCookieStore: InMemoryCookieHeaderStore(),
            tokenAccountStore: InMemoryTokenAccountStore())
        let queue = settings.configWriter.queue
        let changes = OSAllocatedUnfairLock(initialState: [Data]())
        let changed = TestConditionSignal()
        let watcher = ConfigFileWatcher(fileURL: fileURL, queue: queue) {
            if let data = try? Data(contentsOf: fileURL) {
                changes.withLock { $0.append(data) }
                changed.signal()
            }
        }
        settings.configFileWatcher = watcher
        watcher.start()
        defer {
            watcher.stop()
            try? FileManager.default.removeItem(at: fileURL)
        }

        gate.startTracking(on: queue)
        settings.config = testConfig(enabledProviders: [.codex])
        let older = try configStore.encodedData(for: settings.config)
        settings.persistConfigAfterDelay(delay: .zero)
        let delayedWrite = try #require(settings.configPersistTask)
        // Generous budgets cost nothing when the write arrives promptly, and a loaded runner can delay the
        // writer queue's `.utility` work for several seconds.
        guard await gate.started.wait(timeout: .seconds(15)) else {
            gate.resume()
            await delayedWrite.value
            Issue.record("The delayed write did not reach the file store")
            return
        }

        settings.config = testConfig(enabledProviders: [.codex, .claude])
        switch save {
        case .debounced:
            settings.persistConfigAfterDelay(delay: .zero)
            gate.resume()
            await settings.configPersistTask?.value
        case .immediate, .quit:
            DispatchQueue.global(qos: .userInitiated).async { gate.resume() }
            if save == .quit {
                settings.persistPendingConfigNow()
            } else {
                try settings.persistConfigNow()
            }
        }
        let newest = try configStore.encodedData(for: settings.config)
        #expect(try Data(contentsOf: fileURL) == newest)
        await delayedWrite.value
        #expect(try Data(contentsOf: fileURL) == newest)
        #expect(gate.writesOnWriterQueue == [true, true])
        queue.sync { watcher.reconcileCurrentFile() }
        #expect(changes.withLock { $0 }.isEmpty)

        // Reverting to the older app-written bytes is now an external edit.
        try older.write(to: fileURL, options: .atomic)
        try #require(await changed.wait(timeout: .seconds(15)))
        #expect(changes.withLock { $0 } == [older])
    }

    @Test
    func `stale queued revision leaves the newer synchronous write and watcher baseline intact`() async throws {
        let fileURL = TestFixtureScratch.root.appendingPathComponent("settings-stale-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = CodexBarConfigStore(fileURL: fileURL)
        let writer = SettingsConfigWriter(store: store)
        let changes = OSAllocatedUnfairLock(initialState: 0)
        let watcher = ConfigFileWatcher(fileURL: fileURL, queue: writer.queue) {
            changes.withLock { $0 += 1 }
        }
        let older = testConfig(enabledProviders: [.codex])
        let newer = testConfig(enabledProviders: [.codex, .claude])
        let staleRevision = writer.reserveRevision()
        try writer.writeNow(newer, revision: writer.reserveRevision(), watcher: watcher)

        try await writer.writeInBackground(older, revision: staleRevision, watcher: watcher)

        #expect(try Data(contentsOf: fileURL) == store.encodedData(for: newer))
        writer.queue.sync { watcher.reconcileCurrentFile() }
        #expect(changes.withLock { $0 } == 0)
        try store.encodedData(for: older).write(to: fileURL, options: .atomic)
        writer.queue.sync { watcher.reconcileCurrentFile() }
        #expect(changes.withLock { $0 } == 1)
    }

    @Test
    func `settings reloads the reverted file after applying an intermediate edit`() async throws {
        let fileURL = TestFixtureScratch.root.appendingPathComponent("settings-revert-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = CodexBarConfigStore(fileURL: fileURL)
        try store.save(testConfigWithAllProvidersDisabled())
        let settings = SettingsStore(
            userDefaults: InMemoryUserDefaults(),
            configStore: store,
            codexCookieStore: InMemoryCookieHeaderStore(),
            claudeCookieStore: InMemoryCookieHeaderStore(),
            tokenAccountStore: InMemoryTokenAccountStore())
        let queue = settings.configWriter.queue
        let notifications = OSAllocatedUnfairLock(initialState: 0)
        let reloaded = TestConditionSignal()
        let watcher = ConfigFileWatcher(fileURL: fileURL, queue: queue) { [weak settings] in
            let count = notifications.withLock { count in
                count += 1
                return count
            }
            // The test delivers the first reload itself to control which edit it reads.
            guard count == 2 else { return }
            Task { @MainActor in
                settings?.reloadConfig(reason: "file-watch", origin: .localFile)
                reloaded.signal()
            }
        }
        settings.configFileWatcher = watcher
        let firstEdit = try store.encodedData(for: testConfig(enabledProviders: [.codex]))
        let intermediate = try store.encodedData(for: testConfig(enabledProviders: [.codex, .claude]))
        try queue.sync {
            try firstEdit.write(to: fileURL, options: .atomic)
            watcher.reconcileCurrentFile()
            try intermediate.write(to: fileURL, options: .atomic)
        }
        settings.reloadConfig(reason: "file-watch", origin: .localFile)
        #expect(try store.encodedData(for: settings.config) == intermediate)

        try queue.sync {
            try firstEdit.write(to: fileURL, options: .atomic)
            watcher.reconcileCurrentFile()
        }
        try #require(await reloaded.wait())
        #expect(try store.encodedData(for: settings.config) == firstEdit)
        #expect(notifications.withLock { $0 } == 2)
    }

    @Test(arguments: [false, true])
    func `failed settings reload allows a later event for the same valid bytes`(missing: Bool) throws {
        let fileURL = TestFixtureScratch.root.appendingPathComponent("settings-reload-failed-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = CodexBarConfigStore(fileURL: fileURL)
        let original = try store.encodedData(for: testConfigWithAllProvidersDisabled())
        try original.write(to: fileURL, options: .atomic)
        let settings = SettingsStore(
            userDefaults: InMemoryUserDefaults(),
            configStore: store,
            codexCookieStore: InMemoryCookieHeaderStore(),
            claudeCookieStore: InMemoryCookieHeaderStore(),
            tokenAccountStore: InMemoryTokenAccountStore())
        let queue = settings.configWriter.queue
        let notifications = OSAllocatedUnfairLock(initialState: 0)
        let watcher = ConfigFileWatcher(fileURL: fileURL, queue: queue) {
            notifications.withLock { $0 += 1 }
        }
        settings.configFileWatcher = watcher
        // Deliver events explicitly to control what the queued reload sees.
        let edit = try store.encodedData(for: testConfig(enabledProviders: [.codex]))
        try queue.sync {
            watcher.noteAppWrite(data: original)
            try edit.write(to: fileURL, options: .atomic)
            watcher.reconcileCurrentFile()
            if missing {
                try FileManager.default.removeItem(at: fileURL)
            } else {
                try Data("{".utf8).write(to: fileURL, options: .atomic)
            }
        }

        settings.reloadConfig(reason: "file-watch", origin: .localFile)
        #expect(try store.encodedData(for: settings.config) == original)
        #expect(notifications.withLock { $0 } == 1)

        try queue.sync {
            try edit.write(to: fileURL, options: .atomic)
            watcher.reconcileCurrentFile()
        }
        try #require(notifications.withLock { $0 } == 2)
        settings.reloadConfig(reason: "file-watch", origin: .localFile)
        #expect(try store.encodedData(for: settings.config) == edit)
    }

    enum ConfigSave: CaseIterable {
        case debounced, immediate, quit
    }
}

private final class ConfigWriteGate: FileManager, @unchecked Sendable {
    let started = TestConditionSignal()
    private let filePath: String
    private let resumeWrite = DispatchSemaphore(value: 0)
    private let writerQueueKey = DispatchSpecificKey<Bool>()
    private let tracking = OSAllocatedUnfairLock(initialState: (enabled: false, writes: [Bool]()))

    init(fileURL: URL) {
        self.filePath = fileURL.path
        super.init()
    }

    var writesOnWriterQueue: [Bool] {
        self.tracking.withLock { $0.writes }
    }

    func startTracking(on queue: DispatchQueue) {
        queue.setSpecific(key: self.writerQueueKey, value: true)
        self.tracking.withLock { $0.enabled = true }
    }

    func resume() {
        self.resumeWrite.signal()
    }

    override func fileExists(atPath path: String) -> Bool {
        // Each save checks the current file once before replacing it.
        if path == self.filePath {
            let isFirstWrite = self.tracking.withLock { tracking in
                guard tracking.enabled else { return false }
                tracking.writes.append(DispatchQueue.getSpecific(key: self.writerQueueKey) == true)
                return tracking.writes.count == 1
            }
            if isFirstWrite {
                self.started.signal()
                if self.resumeWrite.wait(timeout: .now() + 15) != .success {
                    Issue.record("The test did not release the config write")
                }
            }
        }
        return super.fileExists(atPath: path)
    }
}

@MainActor
private final class DummyStatusController: StatusItemControlling {
    private(set) var shutdowns = 0
    private(set) var didSetSettingsOpenHandler = false

    func setSettingsOpenHandler(_: @escaping @MainActor (SettingsPane?) -> Void) {
        self.didSetSettingsOpenHandler = true
    }

    func openMenuFromShortcut() {}
    func runLoginFlowFromSettings(provider _: UsageProvider) async {}
    func prepareForAppShutdown() {
        self.shutdowns += 1
    }
}
