import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct ClaudeOAuthRejectedLoginLinuxTests {
    enum Path: CaseIterable {
        case auto
        case explicitOAuth
        case delegatedRetry
    }

    /// Answers with a made-up login and counts the usage requests that carry it.
    private actor Service {
        var token = "first"
        var isExpired: Bool
        private(set) var requests: [String] = []

        init(isExpired: Bool) {
            self.isExpired = isExpired
        }

        func signIn(_ token: String) {
            self.token = token
        }

        func send(_ token: String) {
            self.requests.append(token)
        }

        /// In the delegated path, every load first finds an expired login and then the renewed one.
        func credentials(alternating: Bool) throws -> ClaudeOAuthCredentials {
            if alternating {
                defer { self.isExpired.toggle() }
                if self.isExpired { throw ClaudeOAuthCredentialsError.refreshDelegatedToClaudeCLI }
            }
            return ClaudeOAuthRejectedLoginLinuxTests.credentials(self.token)
        }
    }

    private static func credentials(_ token: String) -> ClaudeOAuthCredentials {
        ClaudeOAuthCredentials(
            accessToken: token,
            refreshToken: "refresh-\(token)",
            expiresAt: Date(timeIntervalSinceNow: 3600),
            scopes: ["user:profile"],
            rateLimitTier: nil)
    }

    private let environment = ["CLAUDE_CONFIG_DIR": "/nonexistent/\(UUID().uuidString)"]

    @Test(arguments: Path.allCases)
    func revokedLoginIsSentOnceUntilItChanges(path: Path) async throws {
        let service = Service(isExpired: path == .delegatedRetry)
        try await ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
            for _ in 0..<2 {
                let message = try await self.failureMessage(path: path, service: service)
                #expect(message.contains("claude login"))
                #expect(!message.contains("HTTP 403"))
            }
            let first = await service.requests
            #expect(first == ["first"])

            await service.signIn("second")
            _ = try await self.failureMessage(path: path, service: service)
            let second = await service.requests
            #expect(second == ["first", "second"])
        }
    }

    @Test
    func unauthorizedLoginIsTriedAgainAfterAnHour() {
        let now = Date()
        let login = Self.credentials("first")
        ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
            func isRejected(after seconds: TimeInterval) -> Bool {
                ClaudeOAuthRejectedLogin.recorded(
                    for: login,
                    environment: self.environment,
                    now: now.addingTimeInterval(seconds)) != nil
            }
            ClaudeOAuthRejectedLogin(reason: .unauthorized).record(for: login, environment: self.environment, now: now)
            #expect(isRejected(after: 60))
            #expect(!isRejected(after: 3601))
            ClaudeOAuthRejectedLogin(reason: .revoked).record(for: login, environment: self.environment, now: now)
            #expect(isRejected(after: 86400))
        }
    }

    @Test
    func theUserCanRetryAnUnauthorizedLoginButNotARevokedOne() {
        ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
            for (reason, isStillRejected) in [(.unauthorized, false), (.revoked, true)]
                as [(ClaudeOAuthRejectedLogin.Reason, Bool)]
            {
                let login = Self.credentials(reason.rawValue)
                ClaudeOAuthRejectedLogin(reason: reason).record(for: login, environment: self.environment)
                ProviderInteractionContext.$current.withValue(.userInitiated) {
                    let record = ClaudeOAuthRejectedLogin.recorded(for: login, environment: self.environment)
                    #expect((record != nil) == isStillRejected)
                }
            }
        }
    }

    @Test
    func rejectionsAreKeptPerLoginUpToALimit() {
        let now = Date()
        ClaudeOAuthRejectedLogin.$testStore.withValue(ClaudeOAuthRejectedLogin.MemoryStore()) {
            func record(_ reason: ClaudeOAuthRejectedLogin.Reason, _ token: String, at seconds: Int) {
                ClaudeOAuthRejectedLogin(reason: reason).record(
                    for: Self.credentials(token),
                    environment: self.environment,
                    now: now.addingTimeInterval(TimeInterval(seconds)))
            }
            func reason(_ token: String) -> ClaudeOAuthRejectedLogin.Reason? {
                ClaudeOAuthRejectedLogin.recorded(
                    for: Self.credentials(token),
                    environment: self.environment,
                    now: now)?.reason
            }
            record(.revoked, "first", at: 0)
            record(.revoked, "second", at: 1)
            // A temporary error does not take back a final one.
            record(.unauthorized, "first", at: 2)
            #expect(reason("first") == .revoked)
            #expect(reason("second") == .revoked)

            for index in 0..<(ClaudeOAuthRejectedLogin.recordLimit - 1) {
                record(.revoked, "later-\(index)", at: 10 + index)
            }
            #expect(reason("first") == nil)
            #expect(reason("second") == .revoked)
        }
    }

    @Test
    func temporaryErrorsAreNotRejections() {
        let errors: [ClaudeOAuthFetchError] = [
            .serverError(500, "synthetic failure"),
            .serverError(403, "synthetic block page"),
            .rateLimited(retryAfter: nil),
            .networkError(URLError(.timedOut)),
        ]
        for error in errors {
            #expect(error.credentialRejection == nil)
        }
    }

    private func failureMessage(path: Path, service: Service) async throws -> String {
        let fetcher = ClaudeUsageFetcher(
            browserDetection: BrowserDetection(cacheTTL: 0),
            environment: self.environment,
            runtime: .app,
            dataSource: .oauth,
            preserveInvalidOAuthCache: path == .explicitOAuth)
        let load: @Sendable (
            [String: String],
            Bool,
            Bool) async throws -> ClaudeOAuthCredentials = { _, _, _ in
                try await service.credentials(alternating: path == .delegatedRetry)
            }
        let fetch: @Sendable (String, Bool) async throws -> OAuthUsageResponse = { token, _ in
            await service.send(token)
            throw ClaudeOAuthFetchError.serverError(403, "OAuth token has been revoked.")
        }
        let delegate: @Sendable (
            Date,
            TimeInterval,
            [String: String]) async -> ClaudeOAuthDelegatedRefreshCoordinator.Outcome = { _, _, _ in
                .attemptedFailed("synthetic")
            }
        do {
            _ = try await ClaudeOAuthCredentialsStore.withIsolatedMemoryCacheForTesting {
                try await ClaudeOAuthKeychainPromptPreference.withTaskOverrideForTesting(.onlyOnUserAction) {
                    try await ProviderInteractionContext.$current.withValue(.userInitiated) {
                        try await ClaudeUsageFetcher.$loadOAuthCredentialsOverride.withValue(load) {
                            try await ClaudeUsageFetcher.$fetchOAuthUsageOverride.withValue(fetch) {
                                try await ClaudeUsageFetcher.$delegatedRefreshAttemptOverride.withValue(delegate) {
                                    try await fetcher.loadLatestUsage(model: "sonnet")
                                }
                            }
                        }
                    }
                }
            }
        } catch let ClaudeUsageError.oauthFailed(message) {
            return message
        }
        Issue.record("Expected the revoked login to fail")
        return ""
    }
}
