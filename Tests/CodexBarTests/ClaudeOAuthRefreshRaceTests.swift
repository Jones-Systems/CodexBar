import Foundation
import Security
import Testing
@testable import CodexBarCore

/// Overlapping refreshes of one CodexBar-owned login. Credentials, cache and token endpoint are all made up.
@Suite(.serialized)
struct ClaudeOAuthRefreshRaceTests {
    private typealias Store = ClaudeOAuthCredentialsStore

    private let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let recorder = KeychainCacheStore.OperationRecorder()

    @Test(arguments: [200, 400])
    func `overlapping refreshes send one request and keep the rotated login`(lateStatus: Int) async throws {
        try await self.withCache {
            let loadsAtRequest = LockIsolated<Int?>(nil)
            let transport = ProviderHTTPTransportStub { request in
                if self.count(.store) == 0 {
                    // Hold the first response until the other caller has read the expired login too.
                    let loads = self.count(.load)
                    loadsAtRequest.setValue(loads)
                    try await self.wait { self.count(.load) > loads }
                    return try self.response(request)
                }
                return try self.response(request, status: lateStatus)
            }
            try await Store.$refreshTransport.withValue(transport) {
                let first = Task { try await self.load() }
                try await self.wait { loadsAtRequest.value != nil }
                let second = Task { try await self.load() }
                let firstToken = try await first.value
                #expect(firstToken == "rotated-one")
                let secondToken = try await second.value
                #expect(secondToken == "rotated-one")
                #expect(await transport.requests().count == 1)
                #expect(self.count(.store) == 1)
                #expect(self.count(.clear) == 0)
                try await self.expectLoad("rotated-one")
                #expect(await transport.requests().count == 1)
            }
        }
    }

    @Test
    func `a cancelled caller returns at once and leaves the shared refresh running`() async throws {
        try await self.withCache {
            let loadsAtRequest = LockIsolated<Int?>(nil)
            let transport = ProviderHTTPTransportStub { request in
                let loads = self.count(.load)
                loadsAtRequest.setValue(loads)
                try await self.wait { self.count(.load) > loads }
                return try self.response(request)
            }
            try await Store.$refreshTransport.withValue(transport) {
                let first = Task { try await self.load() }
                try await self.wait { loadsAtRequest.value != nil }
                first.cancel()
                // The response waits for the next load, so this returns only if cancellation does not wait for it.
                await #expect(throws: CancellationError.self) { try await first.value }
                try await self.expectLoad("rotated-one")
                #expect(await transport.requests().count == 1)
            }
        }
    }

    @Test
    func `a failed refresh allows another attempt`() async throws {
        try await self.withCache {
            let failing = ProviderHTTPTransportStub { try self.response($0, status: 500) }
            await Store.$refreshTransport.withValue(failing) {
                await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
            }
            let working = ProviderHTTPTransportStub { try self.response($0) }
            try await Store.$refreshTransport.withValue(working) {
                try await self.expectLoad("rotated-one")
            }
        }
    }

    @Test
    func `two profiles refresh at the same time`() async throws {
        try await self.withCache {
            try self.seed("two")
            let started = LockIsolated(0)
            let transport = ProviderHTTPTransportStub { request in
                started.setValue(started.value + 1)
                try await self.wait { started.value == 2 }
                return try self.response(request)
            }
            try await Store.$refreshTransport.withValue(transport) {
                let first = Task { try await self.load() }
                try await self.wait { started.value == 1 }
                let second = Task { try await self.load("two") }
                let firstToken = try await first.value
                #expect(firstToken == "rotated-one")
                let secondToken = try await second.value
                #expect(secondToken == "rotated-two")
            }
        }
    }

    /// The second case keeps the refresh token and changes only the access token.
    @Test(arguments: ["external", "one"])
    func `late rejection keeps a login saved by another process`(replacement: String) async throws {
        try await self.withCache {
            let transport = ProviderHTTPTransportStub { request in
                try self.seed("one", replacement: replacement)
                return try self.response(request, status: 400)
            }
            try await Store.$refreshTransport.withValue(transport) {
                try await self.expectLoad(replacement)
                try await self.expectLoad(replacement)
                #expect(await transport.requests().count == 1)
                #expect(self.count(.clear) == 0)
                #expect(ClaudeOAuthRefreshFailureGate.currentBlockStatus(environment: self.environment("one")) == nil)
            }
        }
    }

    @Test
    func `a rejected login is kept but not sent again`() async throws {
        try await self.withCache {
            let transport = ProviderHTTPTransportStub { try self.response($0, status: 400) }
            await Store.$refreshTransport.withValue(transport) {
                for _ in 0..<2 {
                    await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
                }
                #expect(self.isBlocked)
                #expect(self.count(.clear) == 0)
                #expect(await transport.requests().count == 1)
            }
        }
    }

    /// The app and the bundled CLI both send the same login. The loser is rejected before the winner saves.
    @Test
    func `a rejection that arrives first leaves the winner able to save`() async throws {
        try await self.withCache {
            let losing = ProviderHTTPTransportStub { try self.response($0, status: 400) }
            await Store.$refreshTransport.withValue(losing) {
                await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
            }
            // The winner is another process with its own record of rejections.
            self.resetFailureGates()
            let winning = ProviderHTTPTransportStub { try self.response($0) }
            try await Store.$refreshTransport.withValue(winning) {
                let winner = try await self.load()
                #expect(winner == "rotated-one")
            }
            let saved = try await self.load()
            #expect(saved == "rotated-one")
        }
    }

    @Test(arguments: [false, true])
    func `a missing entry is not a sign out`(firstSaveFails: Bool) async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let transport = ProviderHTTPTransportStub { request in
                // An older version in another process still deletes a rejected login.
                if !firstSaveFails { self.removeSavedLogin() }
                return try self.response(request)
            }
            try await Store.$refreshTransport.withValue(transport) {
                if firstSaveFails {
                    try await self.withFailingSaves {
                        let unsaved = try await self.load(memory: memory)
                        #expect(unsaved == "rotated-one")
                    }
                    self.removeSavedLogin()
                }
                let current = try await self.load(memory: memory)
                #expect(current == "rotated-one")
                let saved = try await self.load()
                #expect(saved == "rotated-one")
                #expect(await transport.requests().count == 1)
            }
        }
    }

    /// The second status means that the entry was found but could not be decoded.
    @Test(arguments: [errSecAuthFailed, errSecDecode])
    func `an unreadable entry is never overwritten`(status: OSStatus) async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let transport = ProviderHTTPTransportStub { try self.response($0) }
            try await Store.$refreshTransport.withValue(transport) {
                try await self.withFailingSaves {
                    _ = try await self.load(memory: memory)
                }
                try self.seed("one", replacement: "external")
                let stores = self.count(.store)
                try await KeychainCacheStore.withLoadFailureStatusOverrideForTesting(status) {
                    let unsaved = try await self.load(memory: memory)
                    #expect(unsaved == "rotated-one")
                }
                #expect(self.count(.store) == stores)
                #expect(self.count(.clear) == 0)
                let readable = try await self.load(memory: memory)
                #expect(readable == "external")
            }
        }
    }

    @Test
    func `a rejection is recorded after every caller has left`() async throws {
        try await self.withCache {
            let hasStarted = LockIsolated(false)
            let isCancelled = LockIsolated(false)
            let transport = ProviderHTTPTransportStub { request in
                hasStarted.setValue(true)
                try await self.wait { isCancelled.value }
                return try self.response(request, status: 400)
            }
            try await Store.$refreshTransport.withValue(transport) {
                let only = Task { try await self.load() }
                try await self.wait { hasStarted.value }
                only.cancel()
                await #expect(throws: CancellationError.self) { try await only.value }
                isCancelled.setValue(true)
                try await self.wait { self.isBlocked }
                await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
                #expect(await transport.requests().count == 1)
            }
        }
    }

    @Test(arguments: [false, true])
    func `a file that changes before the write is not copied`(changes: Bool) async throws {
        try await self.withCache {
            self.removeSavedLogin()
            let file = self.root.appendingPathComponent("one/.credentials.json")
            try self.loginData("file", access: "access-file", expiresIn: 3600).write(to: file)
            let pending = HookedPendingStore { _ in
                guard changes, var data = try? Data(contentsOf: file) else { return }
                data.append(contentsOf: Array("\n".utf8))
                try? data.write(to: file)
            }
            try await Store.withPendingCacheClearStoreOverrideForTesting(pending) {
                let loaded = try await self.load()
                #expect(loaded == "file")
            }
            #expect(self.count(.store) == (changes ? 0 : 1))
        }
    }

    @Test
    func `a login saved while a file change is handled is kept`() async throws {
        try await self.withCache {
            let file = self.root.appendingPathComponent("one/.credentials.json")
            try self.loginData("file", access: "access-file", expiresIn: 3600).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -60)],
                ofItemAtPath: file.path)
            try self.seed("one", storedAt: Date(timeIntervalSinceNow: -120))
            // The first transaction reads the older login. Another process saves before the second one starts.
            let pending = HookedPendingStore { count in
                if count == 2 { try? self.seed("one", replacement: "external") }
            }
            try await Store.withPendingCacheClearStoreOverrideForTesting(pending) {
                let loaded = try await self.load()
                #expect(loaded == "external")
            }
            #expect(self.count(.clear) == 0)
            #expect(self.count(.store) == 0)
        }
    }

    @Test
    func `a rejected login held only in memory is not sent again`() async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let transport = ProviderHTTPTransportStub { try self.response($0, status: 400) }
            let credentialsURL = self.root.appendingPathComponent("memory-only/credentials.json")
            await Store.withCredentialsURLOverrideForTesting(credentialsURL) {
                let environment = ProcessInfo.processInfo.environment
                defer { ClaudeOAuthRefreshFailureGate.recordSuccess(environment: environment) }
                memory.profileIdentifier = Store.credentialsProfileIdentifier(environment: environment)
                memory.record = ClaudeOAuthCredentialRecord(
                    credentials: ClaudeOAuthCredentials(
                        accessToken: "access-memory",
                        refreshToken: "memory",
                        expiresAt: nil,
                        scopes: [],
                        rateLimitTier: nil),
                    owner: .codexbar,
                    source: .memoryCache)
                await Store.$taskMemoryCacheStoreOverride.withValue(memory) {
                    await Store.$refreshTransport.withValue(transport) {
                        for _ in 0..<2 {
                            _ = await #expect(throws: ClaudeOAuthCredentialsError.self) {
                                try await Store.refreshAccessToken(
                                    refreshToken: "memory",
                                    existingScopes: [],
                                    existingRateLimitTier: nil)
                            }
                        }
                    }
                }
                #expect(memory.record != nil)
                #expect(self.count(.clear) == 0)
                #expect(await transport.requests().count == 1)
            }
        }
    }

    @Test(arguments: [200, 400])
    func `an unavailable lock never queues deletion of an unchecked login`(status: Int) async throws {
        try await self.withCache {
            try await self.withFileLock { pending, breakLock, repairLock in
                let transport = ProviderHTTPTransportStub { request in
                    if status == 400 { try self.seed("one", replacement: "external") }
                    try breakLock()
                    return try self.response(request, status: status)
                }
                let memory = Store.MemoryCacheStore()
                try await Store.$refreshTransport.withValue(transport) {
                    if status == 200 {
                        // The rotated login is the only valid copy, so it stays usable while it cannot be saved.
                        try await self.expectLoad("rotated-one", memory: memory)
                        try await self.expectLoad("rotated-one", memory: memory)
                    } else {
                        await #expect(throws: ClaudeOAuthCredentialsError.self) {
                            try await self.load(memory: memory)
                        }
                        // An ordinary load during the outage must not queue a deletion either.
                        await #expect(throws: ClaudeOAuthCredentialsError.self) {
                            try await self.load(memory: memory)
                        }
                    }
                    try repairLock()
                    #expect(!pending.isPending)
                    let expected = status == 200 ? "rotated-one" : "external"
                    try await self.expectLoad(expected, memory: memory)
                    try await self.expectLoad(expected)
                    #expect(await transport.requests().count == 1)
                }
            }
        }
    }

    @Test(arguments: ["external", "one"])
    func `late success keeps a login saved by another process`(replacement: String) async throws {
        try await self.withCache {
            let transport = ProviderHTTPTransportStub { request in
                try self.seed("one", replacement: replacement)
                return try self.response(request)
            }
            let memory = Store.MemoryCacheStore()
            try await Store.$refreshTransport.withValue(transport) {
                try await self.expectLoad(replacement, memory: memory)
                try await self.expectLoad(replacement, memory: memory)
                try await self.expectLoad(replacement)
                #expect(await transport.requests().count == 1)
                #expect(self.count(.store) == 0)
            }
        }
    }

    @Test
    func `a refresh does not restore a login that was signed out meanwhile`() async throws {
        try await self.withCache {
            let transport = ProviderHTTPTransportStub { request in
                Store.invalidateCache(environment: self.environment("one"))
                return try self.response(request)
            }
            let memory = Store.MemoryCacheStore()
            await Store.$refreshTransport.withValue(transport) {
                for _ in 0..<2 {
                    await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load(memory: memory) }
                }
                #expect(await transport.requests().count == 1)
                #expect(self.count(.store) == 0)
            }
        }
    }

    @Test
    func `a login that could not be saved survives reloads and other profiles`() async throws {
        try await self.withCache {
            try self.seed("two")
            let memory = Store.MemoryCacheStore()
            let transport = ProviderHTTPTransportStub { try self.response($0) }
            try await Store.$refreshTransport.withValue(transport) {
                try await self.withFailingSaves {
                    try await self.expectLoad("rotated-one", memory: memory)
                    try await self.expectLoad("rotated-one", memory: memory)
                    try await self.expectLoad("rotated-two", "two", memory: memory)
                    try await self.expectLoad("rotated-one", memory: memory)
                }
                #expect(self.count(.clear) == 0)
                // The next load saves it, so a fresh launch finds it too.
                try await self.expectLoad("rotated-one", memory: memory)
                #expect(memory.unsavedRotations.count == 1)
                try await self.expectLoad("rotated-one")
                #expect(await transport.requests().count == 2)
            }
        }
    }

    @Test
    func `an unsaved login gives way to a newer saved one`() async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let transport = ProviderHTTPTransportStub { try self.response($0) }
            try await Store.$refreshTransport.withValue(transport) {
                try await self.withFailingSaves {
                    try await self.expectLoad("rotated-one", memory: memory)
                }
                try self.seed("one", replacement: "external")
                try await self.expectLoad("external", memory: memory)
                #expect(memory.unsavedRotations.isEmpty)
                try await self.expectLoad("external")
            }
        }
    }

    @Test
    func `an unsaved login can be refreshed again and then saved`() async throws {
        try await self.withCache {
            let memory = Store.MemoryCacheStore()
            let expiring = ProviderHTTPTransportStub { try self.response($0, expiresIn: 0) }
            let lasting = ProviderHTTPTransportStub { try self.response($0) }
            try await self.withFailingSaves {
                try await Store.$refreshTransport.withValue(expiring) {
                    try await self.expectLoad("rotated-one", memory: memory)
                }
                try await Store.$refreshTransport.withValue(lasting) {
                    try await self.expectLoad("rotated-rotated-one", memory: memory)
                }
            }
            try await self.expectLoad("rotated-rotated-one", memory: memory)
            try await self.expectLoad("rotated-rotated-one")
        }
    }

    // MARK: - Fixtures

    private func environment(_ name: String) -> [String: String] {
        ["HOME": self.root.path, "CLAUDE_CONFIG_DIR": self.root.appendingPathComponent(name).path]
    }

    private func count(_ operation: KeychainCacheStore.Operation) -> Int {
        self.recorder.operations.count(where: { $0 == operation })
    }

    private var isBlocked: Bool {
        ClaudeOAuthRefreshFailureGate.currentBlockStatus(environment: self.environment("one")) != nil
    }

    private func loginData(_ refresh: String, access: String, expiresIn: TimeInterval) throws -> Data {
        let login: [String: Any] = [
            "accessToken": access,
            "refreshToken": refresh,
            "expiresAt": Date(timeIntervalSinceNow: expiresIn).timeIntervalSince1970 * 1000,
            "scopes": ["user:profile"],
        ]
        return try JSONSerialization.data(withJSONObject: ["claudeAiOauth": login])
    }

    /// Removes the saved login of profile one as another process would.
    private func removeSavedLogin() {
        let profile = Store.credentialsProfileIdentifier(environment: self.environment("one"))
        KeychainCacheStore.withOperationRecorderForTesting(nil) {
            _ = KeychainCacheStore.clearResult(key: Store.cacheKeyForTesting(profileIdentifier: profile))
        }
    }

    /// Runs a hook at the start of each cache transaction, numbered from one.
    private final class HookedPendingStore: ClaudeOAuthPendingCacheClearStore, @unchecked Sendable {
        private let base = Store.PendingCacheClearMemoryStore()
        private let count = LockIsolated(0)
        private let hook: (Int) -> Void

        init(hook: @escaping (Int) -> Void) {
            self.hook = hook
        }

        var isPending: Bool {
            self.base.isPending
        }

        func markPending() {
            self.base.markPending()
        }

        func withCacheTransaction(_ operation: (inout Bool) -> Void) {
            self.base.withCacheTransaction(operation)
        }

        func signOutMarker(profileIdentifier: String) -> String? {
            self.base.signOutMarker(profileIdentifier: profileIdentifier)
        }

        func markSignOut(profileIdentifier: String) {
            self.base.markSignOut(profileIdentifier: profileIdentifier)
        }

        func isPending(profileIdentifier: String) -> Bool {
            self.base.isPending(profileIdentifier: profileIdentifier)
        }

        func markPending(profileIdentifier: String) {
            self.base.markPending(profileIdentifier: profileIdentifier)
        }

        func withCacheTransaction(profileIdentifier: String, _ operation: (inout Bool) -> Void) {
            self.base.withCacheTransaction(profileIdentifier: profileIdentifier, operation)
        }

        func withCacheTransaction(
            profileIdentifier: String,
            includingLegacyCleanup operation: (inout Bool, inout Bool) -> Void)
        {
            self.base.withCacheTransaction(profileIdentifier: profileIdentifier, includingLegacyCleanup: operation)
        }

        func withCacheTransaction(
            profileIdentifier: String,
            markPendingOnLockFailure: Bool,
            includingLegacyState operation: (inout Bool, inout Bool, inout Bool) -> Void)
        {
            self.count.setValue(self.count.value + 1)
            self.hook(self.count.value)
            self.base.withCacheTransaction(
                profileIdentifier: profileIdentifier,
                markPendingOnLockFailure: markPendingOnLockFailure,
                includingLegacyState: operation)
        }
    }

    /// Saves an expired login named after the profile, or a valid replacement as another process would.
    private func seed(_ name: String, replacement: String? = nil, storedAt: Date = Date()) throws {
        let data = try self.loginData(
            replacement ?? name,
            access: replacement == nil ? "access-\(name)" : "access-external",
            expiresIn: replacement == nil ? -3600 : 3600)
        let profile = Store.credentialsProfileIdentifier(environment: self.environment(name))
        // Writes from the fixture stand for another process, so the recorder must not see them.
        KeychainCacheStore.withOperationRecorderForTesting(nil) {
            KeychainCacheStore.store(
                key: Store.cacheKeyForTesting(profileIdentifier: profile),
                entry: Store.CacheEntry(data: data, storedAt: storedAt, owner: .codexbar, profileIdentifier: profile))
        }
    }

    /// Without a memory store, a load starts empty, like a fresh launch reading the saved login.
    private func load(
        _ name: String = "one",
        memory: Store.MemoryCacheStore = Store.MemoryCacheStore()) async throws -> String?
    {
        try await Store.$taskMemoryCacheStoreOverride.withValue(memory) {
            try await Store.loadRecordWithAutoRefresh(
                environment: self.environment(name),
                allowKeychainPrompt: false,
                allowClaudeKeychainRepairWithoutPrompt: false).credentials.refreshToken
        }
    }

    /// The macro cannot hold a throwing call inside these closures, so load first.
    private func expectLoad(
        _ expected: String,
        _ name: String = "one",
        memory: Store.MemoryCacheStore = Store.MemoryCacheStore(),
        sourceLocation: SourceLocation = #_sourceLocation) async throws
    {
        let loaded = try await self.load(name, memory: memory)
        #expect(loaded == expected, sourceLocation: sourceLocation)
    }

    private func withFailingSaves(_ operation: () async throws -> Void) async throws {
        try await KeychainCacheStore.withStoreFailureStatusOverrideForTesting(
            errSecInteractionNotAllowed,
            operation: operation)
    }

    /// Uses the real file lock. A folder in place of the lock file makes the lock impossible to open.
    private func withFileLock(
        _ operation: (
            ClaudeOAuthPendingCacheClearUserDefaultsStore,
            @escaping @Sendable () throws -> Void,
            @escaping @Sendable () throws -> Void) async throws -> Void) async throws
    {
        let domain = ScratchUserDefaults.storedName("ClaudeOAuthRefreshRaceTests.\(UUID().uuidString)")
        let lockURL = self.root.appendingPathComponent("cache.lock")
        let pending = ClaudeOAuthPendingCacheClearUserDefaultsStore(domain: domain, key: "pending", lockURL: lockURL)
        defer { ScratchUserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain) }
        try await Store.withPendingCacheClearStoreOverrideForTesting(pending) {
            try await operation(
                pending,
                {
                    try FileManager.default.removeItem(at: lockURL)
                    try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: false)
                },
                { try FileManager.default.removeItem(at: lockURL) })
        }
    }

    private func withCache(_ operation: () async throws -> Void) async throws {
        for name in ["one", "two"] {
            try FileManager.default.createDirectory(
                at: self.root.appendingPathComponent(name),
                withIntermediateDirectories: true)
        }
        defer {
            self.resetFailureGates()
            try? FileManager.default.removeItem(at: self.root)
        }
        KeychainCacheStore.setTestStoreForTesting(true)
        defer { KeychainCacheStore.setTestStoreForTesting(false) }
        let pending = Store.PendingCacheClearMemoryStore()
        try await KeychainCacheStore.withServiceOverrideForTesting(UUID().uuidString) {
            try await ClaudeOAuthKeychainPromptPreference.withTaskOverrideForTesting(.onlyOnUserAction) {
                try await Store.withKeychainAccessOverrideForTesting(true) {
                    try await Store.withEnvironmentCredentialsURLForTesting {
                        try await Store.withIsolatedCredentialsFileTrackingForTesting {
                            try await Store.withPendingCacheClearStoreOverrideForTesting(pending) {
                                try self.seed("one")
                                // Simulated outages last for the whole refresh, so waiting for them is pointless.
                                try await Store.$rotationSaveRetryDelays.withValue([]) {
                                    try await KeychainCacheStore.withOperationRecorderForTesting(
                                        self.recorder,
                                        operation: operation)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func resetFailureGates() {
        Store.withEnvironmentCredentialsURLForTesting {
            for name in ["one", "two"] {
                ClaudeOAuthRefreshFailureGate.recordSuccess(environment: self.environment(name))
            }
        }
    }

    private func response(_ request: URLRequest, status: Int = 200, expiresIn: Int = 3600) throws
        -> (Data, URLResponse)
    {
        var form = URLComponents()
        let requestBody = try #require(request.httpBody)
        form.percentEncodedQuery = String(bytes: requestBody, encoding: .utf8)
        let token = try #require(form.queryItems?.first { $0.name == "refresh_token" }?.value)
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: nil,
            headerFields: nil))
        let body = status == 200
            ? #"{"access_token":"new-\#(token)","refresh_token":"rotated-\#(token)","expires_in":\#(expiresIn)}"#
            : #"{"error":"invalid_grant"}"#
        return (Data(body.utf8), response)
    }

    private func wait(until ready: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while await !ready() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}
