import Foundation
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
                #expect(try await first.value == "rotated-one")
                #expect(try await second.value == "rotated-one")
                #expect(await transport.requests().count == 1)
                #expect(self.count(.store) == 1)
                #expect(self.count(.clear) == 0)
                #expect(try await self.load() == "rotated-one")
                #expect(await transport.requests().count == 1)
            }
        }
    }

    @Test
    func `cancelling the first caller leaves the shared refresh running`() async throws {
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
                #expect(try await self.load() == "rotated-one")
                await #expect(throws: CancellationError.self) { try await first.value }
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
                #expect(try await self.load() == "rotated-one")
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
                #expect(try await first.value == "rotated-one")
                #expect(try await second.value == "rotated-two")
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
                #expect(try await self.load() == replacement)
                #expect(try await self.load() == replacement)
                #expect(await transport.requests().count == 1)
                #expect(self.count(.clear) == 0)
                #expect(ClaudeOAuthRefreshFailureGate.currentBlockStatus(environment: self.environment("one")) == nil)
            }
        }
    }

    @Test
    func `rejection still clears the rejected login`() async throws {
        try await self.withCache {
            let transport = ProviderHTTPTransportStub { try self.response($0, status: 400) }
            await Store.$refreshTransport.withValue(transport) {
                await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
                #expect(self.count(.clear) > 0)
                #expect(ClaudeOAuthRefreshFailureGate.currentBlockStatus(environment: self.environment("one")) != nil)
                await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
                #expect(await transport.requests().count == 1)
            }
        }
    }

    @Test
    func `rejection clears a login held only in memory`() async throws {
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
                        _ = await #expect(throws: ClaudeOAuthCredentialsError.self) {
                            try await Store.refreshAccessToken(
                                refreshToken: "memory",
                                existingScopes: [],
                                existingRateLimitTier: nil)
                        }
                    }
                }
                #expect(memory.record == nil)
                #expect(self.count(.clear) == 0)
            }
        }
    }

    @Test
    func `an unavailable lock never queues deletion of an unchecked login`() async throws {
        let domain = "ClaudeOAuthRefreshRaceTests.\(UUID().uuidString)"
        let lockURL = self.root.appendingPathComponent("cache.lock")
        let pending = ClaudeOAuthPendingCacheClearUserDefaultsStore(domain: domain, key: "pending", lockURL: lockURL)
        defer { UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain) }
        try await self.withCache {
            let transport = ProviderHTTPTransportStub { request in
                try self.seed("one", replacement: "external")
                // A folder in place of the lock file makes the lock impossible to open.
                try FileManager.default.removeItem(at: lockURL)
                try FileManager.default.createDirectory(at: lockURL, withIntermediateDirectories: false)
                return try self.response(request, status: 400)
            }
            try await Store.withPendingCacheClearStoreOverrideForTesting(pending) {
                try await Store.$refreshTransport.withValue(transport) {
                    await #expect(throws: ClaudeOAuthCredentialsError.self) { try await self.load() }
                    try FileManager.default.removeItem(at: lockURL)
                    #expect(!pending.isPending)
                    #expect(try await self.load() == "external")
                }
            }
        }
    }

    // MARK: - Fixtures

    private func environment(_ name: String) -> [String: String] {
        ["HOME": self.root.path, "CLAUDE_CONFIG_DIR": self.root.appendingPathComponent(name).path]
    }

    private func count(_ operation: KeychainCacheStore.Operation) -> Int {
        self.recorder.operations.count(where: { $0 == operation })
    }

    /// Saves an expired login named after the profile, or a valid replacement as another process would.
    private func seed(_ name: String, replacement: String? = nil) throws {
        let expiry = Date(timeIntervalSinceNow: replacement == nil ? -3600 : 3600)
        let login: [String: Any] = [
            "accessToken": replacement == nil ? "access-\(name)" : "access-external",
            "refreshToken": replacement ?? name,
            "expiresAt": expiry.timeIntervalSince1970 * 1000,
            "scopes": ["user:profile"],
        ]
        let data = try JSONSerialization.data(withJSONObject: ["claudeAiOauth": login])
        let profile = Store.credentialsProfileIdentifier(environment: self.environment(name))
        // Writes from the fixture stand for another process, so the recorder must not see them.
        KeychainCacheStore.withOperationRecorderForTesting(nil) {
            KeychainCacheStore.store(
                key: Store.cacheKeyForTesting(profileIdentifier: profile),
                entry: Store.CacheEntry(data: data, storedAt: Date(), owner: .codexbar, profileIdentifier: profile))
        }
    }

    /// Each load starts with empty memory, like a fresh launch reading the saved login.
    private func load(_ name: String = "one") async throws -> String? {
        try await Store.withIsolatedMemoryCacheForTesting {
            try await Store.loadRecordWithAutoRefresh(
                environment: self.environment(name),
                allowKeychainPrompt: false,
                allowClaudeKeychainRepairWithoutPrompt: false).credentials.refreshToken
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

    private func resetFailureGates() {
        Store.withEnvironmentCredentialsURLForTesting {
            for name in ["one", "two"] {
                ClaudeOAuthRefreshFailureGate.recordSuccess(environment: self.environment(name))
            }
        }
    }

    private func response(_ request: URLRequest, status: Int = 200) throws -> (Data, URLResponse) {
        var form = URLComponents()
        form.percentEncodedQuery = try String(bytes: #require(request.httpBody), encoding: .utf8)
        let token = try #require(form.queryItems?.first { $0.name == "refresh_token" }?.value)
        let response = try #require(HTTPURLResponse(
            url: #require(request.url),
            statusCode: status,
            httpVersion: nil,
            headerFields: nil))
        let body = status == 200
            ? #"{"access_token":"new","refresh_token":"rotated-\#(token)","expires_in":3600}"#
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
