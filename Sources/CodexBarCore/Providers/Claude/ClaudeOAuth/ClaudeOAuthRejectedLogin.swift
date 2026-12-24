import Foundation

/// Remembers the last login per profile that Claude's usage service rejected, so it is not sent again. The record
/// names one exact access token and stops applying as soon as the profile has another one.
struct ClaudeOAuthRejectedLogin: LocalizedError, Equatable {
    enum Reason: String {
        case unauthorized
        case missingScope
        case revoked
    }

    let reason: Reason

    /// A 401 does not say whether the login is gone for good, so it is tried again after this time.
    static let unauthorizedRetryInterval: TimeInterval = 60 * 60
    private static let keyPrefix = "claudeOAuthRejectedLoginV1.profile."

    var errorDescription: String? {
        switch self.reason {
        case .unauthorized:
            ClaudeOAuthFetchError.unauthorized.errorDescription
        case .missingScope:
            "Claude OAuth token does not meet scope requirement 'user:profile'. "
                + "Run `claude setup-token` to re-generate credentials, or switch Claude Source to "
                + "Web/CLI."
        case .revoked:
            "Claude OAuth login was revoked. Run `claude login` to sign in again, then refresh."
        }
    }

    static func recorded(
        for credentials: ClaudeOAuthCredentials,
        environment: [String: String],
        now: Date = Date()) -> ClaudeOAuthRejectedLogin?
    {
        guard let record = self.load(key: self.key(environment: environment)),
              record["login"] == self.fingerprint(credentials),
              let reason = record["reason"].flatMap(Reason.init(rawValue:))
        else { return nil }
        if reason == .unauthorized {
            let age = record["at"].flatMap { TimeInterval($0) }.map { now.timeIntervalSince1970 - $0 }
            guard let age, age >= 0, age < self.unauthorizedRetryInterval else { return nil }
        }
        return ClaudeOAuthRejectedLogin(reason: reason)
    }

    func record(for credentials: ClaudeOAuthCredentials, environment: [String: String], now: Date = Date()) {
        Self.save(
            [
                "login": Self.fingerprint(credentials),
                "reason": self.reason.rawValue,
                "at": String(now.timeIntervalSince1970),
            ],
            key: Self.key(environment: environment))
    }

    private static func key(environment: [String: String]) -> String {
        self.keyPrefix + ClaudeOAuthCredentialsStore.credentialsProfileIdentifier(environment: environment)
    }

    private static func fingerprint(_ credentials: ClaudeOAuthCredentials) -> String {
        ClaudeOAuthCredentialsStore.sha256Hex(Data(credentials.accessToken.utf8))
    }

    #if DEBUG
    final class MemoryStore: @unchecked Sendable {
        private let lock = NSLock()
        private var records: [String: [String: String]] = [:]

        subscript(key: String) -> [String: String]? {
            get { self.lock.withLock { self.records[key] } }
            set { self.lock.withLock { self.records[key] = newValue } }
        }
    }

    /// Without a store, tests keep no record, so made-up tokens cannot affect other tests.
    @TaskLocal static var testStore: MemoryStore?
    #endif

    private static func load(key: String) -> [String: String]? {
        #if DEBUG
        if let store = self.testStore { return store[key] }
        if KeychainTestSafety.shouldIsolateUserStateUnderTests() { return nil }
        #endif
        return UserDefaults.standard.dictionary(forKey: key) as? [String: String]
    }

    private static func save(_ record: [String: String], key: String) {
        #if DEBUG
        if let store = self.testStore {
            store[key] = record
            return
        }
        if KeychainTestSafety.shouldIsolateUserStateUnderTests() { return }
        #endif
        UserDefaults.standard.set(record, forKey: key)
    }
}
