import Foundation
import Testing
@testable import CodexBarCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Saves of refreshed logins that meet another process. Logins, cache and token endpoint are all made up.
@Suite(.serialized)
struct ClaudeOAuthRefreshSaveLinuxTests {
    private typealias Store = ClaudeOAuthCredentialsStore

    /// Answers a refresh of "old" with "new" after running a hook that stands for another process.
    private struct Transport: ProviderHTTPTransport {
        var whileRunning: @Sendable () throws -> Void = {}

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            try self.whileRunning()
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil))
            return (Data(#"{"access_token":"access-new","refresh_token":"new","expires_in":3600}"#.utf8), response)
        }
    }

    private struct WrongShape: Codable {
        let value: String
    }

    private let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    #if canImport(Darwin)
    /// A plain name would leave a settings file in `~/Library/Preferences`.
    private let domain = TestFixtureScratch.root
        .appendingPathComponent("ClaudeOAuthRefreshSaveLinuxTests.\(UUID().uuidString)").path
    #else
    private let domain = "ClaudeOAuthRefreshSaveLinuxTests.\(UUID().uuidString)"
    #endif

    /// `main` waits for the lock and saves. The process may exit as soon as the caller returns.
    @Test(arguments: [false, true])
    func aRefreshReturnsOnlyAfterALongHeldLockLetItSave(callerIsCancelled: Bool) async throws {
        try await self.withCache {
            let lockPath = self.lockURL.path
            let isHeld = Signal()
            let releaseLock = Signal()
            defer { releaseLock.send() }
            let transport = Transport {
                let holder = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
                try #require(holder >= 0)
                try #require(flock(holder, LOCK_EX | LOCK_NB) == 0)
                isHeld.send()
                Thread.detachNewThread {
                    if callerIsCancelled {
                        releaseLock.wait(timeout: 10)
                        Thread.sleep(forTimeInterval: 0.02)
                    } else {
                        Thread.sleep(forTimeInterval: 0.25)
                    }
                    _ = flock(holder, LOCK_UN)
                    close(holder)
                }
            }
            try await Store.$refreshTransport.withValue(transport) {
                let caller = Task { try await self.load() }
                if callerIsCancelled {
                    while !isHeld.isSent {
                        try await Task.sleep(for: .milliseconds(2))
                    }
                    // Let the response return and reach the blocking flock save before cancelling.
                    try await Task.sleep(for: .milliseconds(200))
                    caller.cancel()
                    releaseLock.send()
                    await #expect(throws: CancellationError.self) { try await caller.value }
                } else {
                    let loaded = try await caller.value
                    #expect(loaded == "new")
                }
                #expect(self.savedToken == "new")
            }
        }
    }

    @Test
    func aShortOutageDoesNotLeaveARefreshedLoginUnsaved() async throws {
        try await self.withCache {
            // Only the comparing read fails, and only for a moment.
            let transport = Transport {
                self.saveUndecodableEntry()
                Thread.detachNewThread {
                    Thread.sleep(forTimeInterval: 0.08)
                    Store.withEnvironmentCredentialsURLForTesting { self.save("old", expiresIn: -3600) }
                }
            }
            let delays = Array(repeating: Duration.milliseconds(10), count: 200)
            try await Store.$rotationSaveRetryDelays.withValue(delays) {
                try await Store.$refreshTransport.withValue(transport) {
                    let loaded = try await self.load()
                    #expect(loaded == "new")
                    #expect(self.savedToken == "new")
                }
            }
        }
    }

    @Test
    func aRefreshNeverReplacesAnUndecodableEntry() async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let transport = Transport { self.saveUndecodableEntry() }
            try await Store.$refreshTransport.withValue(transport) {
                for _ in 0..<2 {
                    let loaded = try await self.load(memory: memory)
                    #expect(loaded == "new")
                    #expect(self.hasUndecodableEntry)
                }
                // It was another login all along.
                self.save("other", expiresIn: 3600)
                let loaded = try await self.load(memory: memory)
                #expect(loaded == "other")
                #expect(self.savedToken == "other")
            }
        }
    }

    @Test(arguments: [false, true])
    func aSignOutInAnotherProcessIsNotUndone(firstSaveFails: Bool) async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let transport = Transport {
                if firstSaveFails {
                    self.saveUndecodableEntry()
                } else {
                    self.signOutInAnotherProcess()
                }
            }
            await Store.$refreshTransport.withValue(transport) {
                if firstSaveFails {
                    let loaded = try? await self.load(memory: memory)
                    #expect(loaded == "new")
                    self.signOutInAnotherProcess()
                }
                for _ in 0..<2 {
                    await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load(memory: memory) }
                }
                #expect(self.savedToken == nil)
                #expect(memory.record == nil)
                #expect(memory.unsavedRotations.isEmpty)
            }
        }
    }

    @Test
    func anAutomaticRemovalTakesOnlyTheLoginItLookedAt() async throws {
        try await self.withCache {
            let used = ClaudeOAuthCredentials.historyOwnerIdentifier(forRefreshToken: "used")
            self.save("newer", expiresIn: 3600)
            Store.invalidateCache(environment: self.environment, ifHistoryOwner: used)
            #expect(self.savedToken == "newer")
            Store.invalidateCache(environment: self.environment, ifHistoryOwner: nil)
            #expect(self.savedToken == "newer")
            self.save("used", expiresIn: 3600)
            Store.invalidateCache(environment: self.environment, ifHistoryOwner: used)
            #expect(self.savedToken == nil)
        }
    }

    @Test
    func aTemporaryRejectionKeepsTheLoginWhenTheSourceBecomesAuto() async throws {
        try await self.withCache {
            self.save("working", expiresIn: 3600)
            let credentials = try ClaudeOAuthCredentials.parse(data: self.loginData("working", expiresIn: 3600))
            let load: @Sendable (
                [String: String],
                Bool,
                Bool) async throws -> ClaudeOAuthCredentials = { _, _, _ in credentials }
            let fetch: @Sendable (String, Bool) async throws -> OAuthUsageResponse = { _, _ in
                throw ClaudeOAuthFetchError.unauthorized
            }
            await ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
                for isExplicitOAuth in [true, false] {
                    let fetcher = ClaudeUsageFetcher(
                        browserDetection: BrowserDetection(cacheTTL: 0),
                        environment: self.environment,
                        runtime: .app,
                        dataSource: .oauth,
                        preserveInvalidOAuthCache: isExplicitOAuth)
                    await ClaudeUsageFetcher.$loadOAuthCredentialsOverride.withValue(load) {
                        await ClaudeUsageFetcher.$fetchOAuthUsageOverride.withValue(fetch) {
                            await #expect(throws: ClaudeUsageError.self) {
                                try await fetcher.loadLatestUsage(model: "sonnet")
                            }
                        }
                    }
                    #expect(self.savedToken == "working")
                }
            }
        }
    }

    /// Claude Code may hold a working login where CodexBar cannot read it, so Auto must still reach its CLI.
    @Test(arguments: [0, 7200])
    func autoFallsBackToTheCLIWhileTheSavedLoginIsRejected(rejectedSecondsAgo: Int) async throws {
        try await self.withCache {
            self.save("rejected", expiresIn: 3600)
            try self.identifyAccount()
            let login = try self.credentials("rejected")
            try await ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
                let before = await self.isCLIAvailable(.always)
                #expect(!before)
                if rejectedSecondsAgo == 0 {
                    let sent = try await self.fetchInBackground { _ in throw ClaudeOAuthFetchError.unauthorized }
                    #expect(sent == ["access-rejected"])
                } else {
                    // An expired login is not sent again, so its rejection is not renewed.
                    self.save("rejected", expiresIn: -3600)
                    ClaudeOAuthRejectedLogin(reason: .unauthorized).record(
                        for: login,
                        environment: self.environment,
                        now: Date(timeIntervalSinceNow: -TimeInterval(rejectedSecondsAgo)))
                }
                #expect(self.savedToken == "rejected")
                let after = await self.isCLIAvailable(.always)
                #expect(after)
                let withoutConsent = await self.isCLIAvailable(.onlyOnUserAction)
                #expect(!withoutConsent)

                // Another login was never rejected.
                self.save("other", expiresIn: 3600)
                let other = await self.isCLIAvailable(.always)
                #expect(!other)
            }
        }
    }

    @Test
    func autoUsesTheCredentialsFileWhileTheSavedLoginIsRejected() async throws {
        try await self.withCache {
            self.save("rejected", expiresIn: 3600)
            try self.identifyAccount()
            try self.writeCredentialsFile("file")
            let usage = try self.usage()
            try await ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
                let respond: @Sendable (String) throws -> OAuthUsageResponse = { token in
                    guard token == "access-file" else { throw ClaudeOAuthFetchError.unauthorized }
                    return usage
                }
                let first = try await self.fetchInBackground(respond)
                #expect(first == ["access-rejected", "access-file"])
                let second = try await self.fetchInBackground(respond)
                #expect(second == ["access-file"])
                #expect(self.savedToken == "rejected")
                // As on `main`, a usable login in the file keeps Auto on OAuth.
                let isCLIAvailable = await self.isCLIAvailable(.always)
                #expect(!isCLIAvailable)
            }
        }
    }

    @Test
    func aSuccessfulManualRefreshEndsTheRejection() async throws {
        try await self.withCache {
            self.save("working", expiresIn: 3600)
            let usage = try self.usage()
            try await ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
                let rejected = try await self.fetchInBackground { _ in throw ClaudeOAuthFetchError.unauthorized }
                #expect(rejected == ["access-working"])
                let paused = try await self.fetchInBackground { _ in usage }
                #expect(paused.isEmpty)
                let manual = try await self.fetch(.userInitiated) { _ in usage }
                #expect(manual == ["access-working"])
                let resumed = try await self.fetchInBackground { _ in usage }
                #expect(resumed == ["access-working"])
            }
        }
    }

    /// A marker set before the lock is held could be read together with the login that is about to be removed.
    @Test
    func aSignOutIsMarkedTogetherWithTheRemoval() async throws {
        try await self.withCache {
            let holder = open(self.lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
            try #require(holder >= 0)
            defer { close(holder) }
            try #require(flock(holder, LOCK_EX | LOCK_NB) == 0)
            let before = self.makePendingStore().signOutMarker(profileIdentifier: self.profile)
            let signOut = Task { Store.invalidateCache(environment: self.environment) }
            try await Task.sleep(for: .milliseconds(30))
            #expect(self.savedToken == "old")
            #expect(self.makePendingStore().signOutMarker(profileIdentifier: self.profile) == before)
            _ = flock(holder, LOCK_UN)
            await signOut.value
            #expect(self.savedToken == nil)
            #expect(self.makePendingStore().signOutMarker(profileIdentifier: self.profile) != before)
        }
    }

    // MARK: - Fixtures

    private actor SentTokens {
        private(set) var all: [String] = []

        func add(_ token: String) {
            self.all.append(token)
        }
    }

    private func credentials(_ token: String) throws -> ClaudeOAuthCredentials {
        try ClaudeOAuthCredentials.parse(data: self.loginData(token, expiresIn: 3600))
    }

    private func usage() throws -> OAuthUsageResponse {
        try ClaudeOAuthUsageFetcher._decodeUsageResponseForTesting(Data("""
        {"five_hour":{"utilization":7,"resets_at":"2030-01-01T00:00:00.000Z"}}
        """.utf8))
    }

    private func identifyAccount() throws {
        try Data(#"{"oauthAccount":{"accountUuid":"synthetic"}}"#.utf8)
            .write(to: self.root.appendingPathComponent("profile/.config.json"))
    }

    /// Writes a file older than the saved login, so it does not count as a newer sign-in.
    private func writeCredentialsFile(_ token: String) throws {
        let file = self.root.appendingPathComponent("profile/.credentials.json")
        try self.loginData(token, expiresIn: 3600).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -60)],
            ofItemAtPath: file.path)
    }

    private func fetchInBackground(
        _ respond: @escaping @Sendable (String) throws -> OAuthUsageResponse) async throws -> [String]
    {
        try await self.fetch(.background, respond)
    }

    /// Fetches usage as Auto does and returns the access tokens that were sent.
    private func fetch(
        _ interaction: ProviderInteraction,
        _ respond: @escaping @Sendable (String) throws -> OAuthUsageResponse) async throws -> [String]
    {
        let sent = SentTokens()
        let send: @Sendable (String, Bool) async throws -> OAuthUsageResponse = { token, _ in
            await sent.add(token)
            return try respond(token)
        }
        let fetcher = ClaudeUsageFetcher(
            browserDetection: BrowserDetection(cacheTTL: 0),
            environment: self.environment,
            runtime: .app,
            dataSource: .oauth,
            oauthSafeCredentialSourcesOnly: true)
        await Store.$taskMemoryCacheStoreOverride.withValue(Store.MemoryCacheStore()) {
            await ProviderInteractionContext.$current.withValue(interaction) {
                await ClaudeUsageFetcher.$fetchOAuthUsageOverride.withValue(send) {
                    _ = try? await fetcher.loadLatestUsage(model: "sonnet")
                }
            }
        }
        return await sent.all
    }

    private func isCLIAvailable(_ promptMode: ClaudeOAuthKeychainPromptMode) async -> Bool {
        let browserDetection = BrowserDetection(cacheTTL: 0)
        let strategy = ClaudeCLIFetchStrategy(
            useWebExtras: false,
            includePrepaidBalance: false,
            manualCookieHeader: nil,
            browserDetection: browserDetection,
            hasWebFallback: false)
        let context = ProviderFetchContext(
            runtime: .app,
            sourceMode: .auto,
            includeCredits: false,
            webTimeout: 1,
            webDebugDumpHTML: false,
            verbose: false,
            env: self.environment,
            settings: nil,
            fetcher: UsageFetcher(environment: self.environment),
            claudeFetcher: ClaudeUsageFetcher(browserDetection: browserDetection, environment: self.environment),
            browserDetection: browserDetection)
        return await ClaudeCLIBackgroundAvailability.withIsolatedStoreForTesting {
            await KeychainAccessGate.withTaskOverrideForTesting(false) {
                await ClaudeOAuthKeychainPromptPreference.withTaskOverrideForTesting(promptMode) {
                    await ClaudeCLIResolver.withResolvedBinaryPathOverrideForTesting("/bin/echo") {
                        await Store.$taskMemoryCacheStoreOverride.withValue(Store.MemoryCacheStore()) {
                            await ProviderInteractionContext.$current.withValue(.background) {
                                await strategy.isAvailable(context)
                            }
                        }
                    }
                }
            }
        }
    }

    private final class Signal: @unchecked Sendable {
        private let condition = NSCondition()
        private var sent = false

        var isSent: Bool {
            self.condition.lock()
            defer { self.condition.unlock() }
            return self.sent
        }

        func send() {
            self.condition.lock()
            self.sent = true
            self.condition.broadcast()
            self.condition.unlock()
        }

        func wait(timeout: TimeInterval) {
            let deadline = Date(timeIntervalSinceNow: timeout)
            self.condition.lock()
            defer { self.condition.unlock() }
            while !self.sent {
                if !self.condition.wait(until: deadline) {
                    break
                }
            }
        }
    }

    private var environment: [String: String] {
        ["HOME": self.root.path, "CLAUDE_CONFIG_DIR": self.root.appendingPathComponent("profile").path]
    }

    private var lockURL: URL {
        self.root.appendingPathComponent("cache.lock")
    }

    private var profile: String {
        Store.credentialsProfileIdentifier(environment: self.environment)
    }

    private var cacheKey: KeychainCacheStore.Key {
        Store.cacheKeyForTesting(profileIdentifier: self.profile)
    }

    private var savedToken: String? {
        guard case let .found(entry) = KeychainCacheStore.load(key: self.cacheKey, as: Store.CacheEntry.self)
        else { return nil }
        return try? ClaudeOAuthCredentials.parse(data: entry.data).refreshToken
    }

    private var hasUndecodableEntry: Bool {
        guard case .invalid = KeychainCacheStore.load(key: self.cacheKey, as: Store.CacheEntry.self)
        else { return false }
        return true
    }

    private func makePendingStore() -> ClaudeOAuthPendingCacheClearUserDefaultsStore {
        ClaudeOAuthPendingCacheClearUserDefaultsStore(domain: self.domain, key: "pending", lockURL: self.lockURL)
    }

    /// Another process has its own lock store and shares only the defaults domain, the lock file and the cache.
    private func signOutInAnotherProcess() {
        self.makePendingStore().markSignOut(profileIdentifier: self.profile)
        _ = KeychainCacheStore.clearResult(key: self.cacheKey)
    }

    private func saveUndecodableEntry() {
        KeychainCacheStore.withServiceOverrideForTesting(self.domain) {
            KeychainCacheStore.store(key: self.cacheKey, entry: WrongShape(value: "synthetic"))
        }
    }

    private func loginData(_ token: String, expiresIn: TimeInterval) -> Data {
        let expiresAt = Int(Date(timeIntervalSinceNow: expiresIn).timeIntervalSince1970 * 1000)
        return Data("""
        {"claudeAiOauth":{"accessToken":"access-\(token)","refreshToken":"\(token)",\
        "expiresAt":\(expiresAt),"scopes":["user:profile"]}}
        """.utf8)
    }

    private func save(_ token: String, expiresIn: TimeInterval) {
        // Task-local values do not reach the threads that stand for another process.
        KeychainCacheStore.withServiceOverrideForTesting(self.domain) {
            KeychainCacheStore.store(
                key: self.cacheKey,
                entry: Store.CacheEntry(
                    data: self.loginData(token, expiresIn: expiresIn),
                    storedAt: Date(),
                    owner: .codexbar,
                    profileIdentifier: self.profile))
        }
    }

    /// Without a memory store, a load starts empty, like a fresh launch reading the saved login.
    private func load(memory: Store.MemoryCacheStore = Store.MemoryCacheStore()) async throws -> String? {
        try await Store.$taskMemoryCacheStoreOverride.withValue(memory) {
            try await Store.loadRecordWithAutoRefresh(
                environment: self.environment,
                allowKeychainPrompt: false,
                allowClaudeKeychainRepairWithoutPrompt: false).credentials.refreshToken
        }
    }

    private func withCache(_ operation: () async throws -> Void) async throws {
        try FileManager.default.createDirectory(
            at: self.root.appendingPathComponent("profile"),
            withIntermediateDirectories: true)
        KeychainCacheStore.setTestStoreForTesting(true)
        defer {
            KeychainCacheStore.setTestStoreForTesting(false)
            UserDefaults(suiteName: self.domain)?.removePersistentDomain(forName: self.domain)
            try? FileManager.default.removeItem(at: self.root)
        }
        try await KeychainCacheStore.withServiceOverrideForTesting(self.domain) {
            try await ClaudeOAuthKeychainPromptPreference.withTaskOverrideForTesting(.onlyOnUserAction) {
                try await Store.withKeychainAccessOverrideForTesting(true) {
                    try await Store.withEnvironmentCredentialsURLForTesting {
                        try await Store.withIsolatedCredentialsFileTrackingForTesting {
                            try await Store.withPendingCacheClearStoreOverrideForTesting(self.makePendingStore()) {
                                try await Store.$rotationSaveRetryDelays.withValue([]) {
                                    self.save("old", expiresIn: -3600)
                                    try await operation()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
