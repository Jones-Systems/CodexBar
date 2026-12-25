import CodexBarCore
import Foundation
@testable import CodexBar
#if os(macOS)
import AppKit
#endif

/// No Foundation search-domain fallback or persistent writes, including for absent keys.
final class InMemoryUserDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any]

    init(values: [String: Any] = [:]) {
        self.values = values
        super.init(suiteName: "InMemoryUserDefaults-\(UUID().uuidString)")!
    }

    override func object(forKey defaultName: String) -> Any? {
        self.lock.withLock { self.values[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        self.lock.withLock { self.values[defaultName] = value }
    }

    override func removeObject(forKey defaultName: String) {
        self.set(nil as Any?, forKey: defaultName)
    }

    override func bool(forKey defaultName: String) -> Bool {
        (self.object(forKey: defaultName) as? NSNumber)?.boolValue ?? false
    }

    override func integer(forKey defaultName: String) -> Int {
        (self.object(forKey: defaultName) as? NSNumber)?.intValue ?? 0
    }

    override func float(forKey defaultName: String) -> Float {
        (self.object(forKey: defaultName) as? NSNumber)?.floatValue ?? 0
    }

    override func double(forKey defaultName: String) -> Double {
        (self.object(forKey: defaultName) as? NSNumber)?.doubleValue ?? 0
    }

    override func string(forKey defaultName: String) -> String? {
        self.object(forKey: defaultName) as? String
    }

    override func array(forKey defaultName: String) -> [Any]? {
        self.object(forKey: defaultName) as? [Any]
    }

    override func dictionary(forKey defaultName: String) -> [String: Any]? {
        self.object(forKey: defaultName) as? [String: Any]
    }

    override func data(forKey defaultName: String) -> Data? {
        self.object(forKey: defaultName) as? Data
    }

    override func stringArray(forKey defaultName: String) -> [String]? {
        self.object(forKey: defaultName) as? [String]
    }

    override func url(forKey defaultName: String) -> URL? {
        self.object(forKey: defaultName) as? URL
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        self.set(value as Any, forKey: defaultName)
    }

    override func set(_ value: Int, forKey defaultName: String) {
        self.set(value as Any, forKey: defaultName)
    }

    override func set(_ value: Float, forKey defaultName: String) {
        self.set(value as Any, forKey: defaultName)
    }

    override func set(_ value: Double, forKey defaultName: String) {
        self.set(value as Any, forKey: defaultName)
    }

    override func set(_ url: URL?, forKey defaultName: String) {
        self.set(url as Any?, forKey: defaultName)
    }

    override func dictionaryRepresentation() -> [String: Any] {
        self.lock.withLock { self.values }
    }
}

/// A named settings suite kept in the test folder. A plain name would leave a file in `~/Library/Preferences`,
/// even after the suite is emptied.
final class ScratchUserDefaults: UserDefaults, @unchecked Sendable {
    private static let directory: URL = {
        let url = TestFixtureScratch.root.appendingPathComponent("settings-suites", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// The name to use when app code opens the suite itself.
    static func storedName(_ name: String) -> String {
        guard !name.hasPrefix("/") else { return name }
        return self.directory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-")).path
    }

    override init?(suiteName name: String?) {
        super.init(suiteName: name.map(Self.storedName))
    }

    override func persistentDomain(forName name: String) -> [String: Any]? {
        super.persistentDomain(forName: Self.storedName(name))
    }

    override func setPersistentDomain(_ domain: [String: Any], forName name: String) {
        super.setPersistentDomain(domain, forName: Self.storedName(name))
    }

    override func removePersistentDomain(forName name: String) {
        super.removePersistentDomain(forName: Self.storedName(name))
    }
}

final class InMemoryCookieHeaderStore: CookieHeaderStoring, @unchecked Sendable {
    var value: String?

    init(value: String? = nil) {
        self.value = value
    }

    func loadCookieHeader() throws -> String? {
        self.value
    }

    func storeCookieHeader(_ header: String?) throws {
        self.value = header
    }
}

final class InMemoryTokenAccountStore: ProviderTokenAccountStoring, @unchecked Sendable {
    var accounts: [UsageProvider: ProviderTokenAccountData] = [:]
    private let fileURL: URL

    init(fileURL: URL = TestFixtureScratch.root.appendingPathComponent(
        "token-accounts-\(UUID().uuidString).json"))
    {
        self.fileURL = fileURL
    }

    func loadAccounts() throws -> [UsageProvider: ProviderTokenAccountData] {
        self.accounts
    }

    func storeAccounts(_ accounts: [UsageProvider: ProviderTokenAccountData]) throws {
        self.accounts = accounts
    }

    func ensureFileExists() throws -> URL {
        self.fileURL
    }
}

func testConfigStore(suiteName: String, reset: Bool = true) -> CodexBarConfigStore {
    let sanitized = suiteName.replacingOccurrences(of: "/", with: "-")
    let base = TestFixtureScratch.root
        .appendingPathComponent("codexbar-tests", isDirectory: true)
        .appendingPathComponent(sanitized, isDirectory: true)
    let url = base.appendingPathComponent("config.json")
    if reset {
        try? FileManager.default.removeItem(at: url)
    }
    return CodexBarConfigStore(fileURL: url)
}

@MainActor
func testConfigWithAllProvidersDisabled() -> CodexBarConfig {
    testConfig(enabledProviders: [])
}

@MainActor
func testConfig(enabledProviders: Set<UsageProvider>) -> CodexBarConfig {
    let metadata = ProviderRegistry.shared.metadata
    var config = CodexBarConfig.makeDefault(metadata: metadata)
    for index in config.providers.indices {
        guard let provider = config.providers[index].id.firstPartyProvider,
              metadata[provider] != nil else { continue }
        config.providers[index].enabled = enabledProviders.contains(provider)
    }
    return config
}

final class TestConditionSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var currentCount = 0
    private var waiters: [UUID: (target: Int, continuation: CheckedContinuation<Bool, Never>)] = [:]

    func advance(to count: Int) {
        let ready: [CheckedContinuation<Bool, Never>] = self.lock.withLock {
            self.currentCount = max(self.currentCount, count)
            return self.lockedDrainReadyWaiters()
        }
        for continuation in ready {
            continuation.resume(returning: true)
        }
    }

    func signal() {
        let ready: [CheckedContinuation<Bool, Never>] = self.lock.withLock {
            self.currentCount += 1
            return self.lockedDrainReadyWaiters()
        }
        for continuation in ready {
            continuation.resume(returning: true)
        }
    }

    func wait(until count: Int = 1, timeout: Duration = .seconds(5)) async -> Bool {
        if self.lock.withLock({ self.currentCount >= count }) {
            return true
        }
        let id = UUID()
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.finishWaiter(id: id, result: false)
        }
        defer { timeoutTask.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediateResult: Bool? = self.lock.withLock {
                    if self.currentCount >= count {
                        return true
                    }
                    if Task.isCancelled {
                        return false
                    }
                    self.waiters[id] = (target: count, continuation: continuation)
                    return nil
                }
                if let immediateResult {
                    continuation.resume(returning: immediateResult)
                }
            }
        } onCancel: {
            self.finishWaiter(id: id, result: false)
        }
    }

    private func lockedDrainReadyWaiters() -> [CheckedContinuation<Bool, Never>] {
        let readyIDs = self.waiters.compactMap { id, waiter in
            self.currentCount >= waiter.target ? id : nil
        }
        return readyIDs.compactMap { self.waiters.removeValue(forKey: $0)?.continuation }
    }

    private func finishWaiter(id: UUID, result: Bool) {
        let continuation = self.lock.withLock {
            self.waiters.removeValue(forKey: id)?.continuation
        }
        continuation?.resume(returning: result)
    }
}

@MainActor
func testSettingsStore(
    suiteName: String,
    tokenAccountStore: any ProviderTokenAccountStoring = InMemoryTokenAccountStore(),
    config: CodexBarConfig? = nil,
    prepareDefaults: ((UserDefaults) -> Void)? = nil) -> SettingsStore
{
    let isolatedSuiteName = "\(suiteName)-\(UUID().uuidString)"
    let defaults = InMemoryUserDefaults()
    prepareDefaults?(defaults)
    let configStore = testConfigStore(suiteName: isolatedSuiteName)
    if let config {
        do {
            try configStore.save(config)
        } catch {
            preconditionFailure("Could not save test config: \(error)")
        }
    }
    return SettingsStore(
        userDefaults: defaults,
        configStore: configStore,
        codexCookieStore: InMemoryCookieHeaderStore(),
        claudeCookieStore: InMemoryCookieHeaderStore(),
        tokenAccountStore: tokenAccountStore)
}

#if os(macOS)
@MainActor
func testStatusBar() -> NSStatusBar {
    // Standalone NSStatusBar instances can crash during swiftpm-testing-helper teardown.
    .system
}

@MainActor
@discardableResult
func withStatusItemControllerForTesting<T>(
    store: UsageStore,
    settings: SettingsStore,
    fetcher: UsageFetcher,
    account: AccountInfo? = nil,
    statusBar: NSStatusBar = .system,
    operation: (StatusItemController) throws -> T) rethrows -> T
{
    let controller = StatusItemController(
        store: store,
        settings: settings,
        account: account ?? AccountInfo(email: nil, plan: nil),
        updater: DisabledUpdaterController(),
        preferencesSelection: PreferencesSelection(),
        statusBar: statusBar)
    defer { controller.releaseStatusItemsForTesting() }
    return try operation(controller)
}

@MainActor
@discardableResult
func withStatusItemControllerForTesting<T>(
    store: UsageStore,
    settings: SettingsStore,
    fetcher: UsageFetcher,
    account: AccountInfo? = nil,
    statusBar: NSStatusBar = .system,
    operation: (StatusItemController) async throws -> T) async rethrows -> T
{
    let controller = StatusItemController(
        store: store,
        settings: settings,
        account: account ?? AccountInfo(email: nil, plan: nil),
        updater: DisabledUpdaterController(),
        preferencesSelection: PreferencesSelection(),
        statusBar: statusBar)
    defer { controller.releaseStatusItemsForTesting() }
    return try await operation(controller)
}
#endif

func testPlanUtilizationHistoryStore(suiteName: String, reset: Bool = true) -> PlanUtilizationHistoryStore {
    let sanitized = suiteName.replacingOccurrences(of: "/", with: "-")
    let base = TestFixtureScratch.root
        .appendingPathComponent("codexbar-tests", isDirectory: true)
        .appendingPathComponent(sanitized, isDirectory: true)
    let url = base.appendingPathComponent("history", isDirectory: true)
    if reset {
        try? FileManager.default.removeItem(at: url)
    }
    return PlanUtilizationHistoryStore(directoryURL: url)
}
