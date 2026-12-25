import Foundation

/// Remembers the latest logins of a profile that Claude's usage service rejected, so they are not sent again. Each
/// record names one exact access token and applies to no other.
struct ClaudeOAuthRejectedLogin: LocalizedError, Equatable {
    enum Reason: String {
        case unauthorized
        case missingScope
        case revoked

        /// Only a final rejection may remove a saved login.
        var isFinal: Bool {
            self != .unauthorized
        }
    }

    let reason: Reason

    /// A 401 does not say whether the login is gone for good. It is tried again after this time, or when the user asks.
    static let unauthorizedRetryInterval: TimeInterval = 60 * 60
    static let recordLimit = 8
    private static let recordLock = NSLock()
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
        guard let record = self.load(key: self.key(environment: environment))[self.fingerprint(credentials)],
              let reason = record["reason"].flatMap(Reason.init(rawValue:))
        else { return nil }
        if !reason.isFinal {
            guard ProviderInteractionContext.current != .userInitiated else { return nil }
            let age = record["at"].flatMap { TimeInterval($0) }.map { now.timeIntervalSince1970 - $0 }
            guard let age, age >= 0, age < self.unauthorizedRetryInterval else { return nil }
        }
        return ClaudeOAuthRejectedLogin(reason: reason)
    }

    func record(for credentials: ClaudeOAuthCredentials, environment: [String: String], now: Date = Date()) {
        let key = Self.key(environment: environment)
        let login = Self.fingerprint(credentials)
        Self.recordLock.withLock {
            var records = Self.load(key: key)
            let known = records[login]?["reason"].flatMap(Reason.init(rawValue:))
            // A temporary error does not take back a final one.
            if known?.isFinal == true, !self.reason.isFinal { return }
            records[login] = ["reason": self.reason.rawValue, "at": String(now.timeIntervalSince1970)]
            while records.count > Self.recordLimit {
                let oldest = records.min { Self.time(of: $0.value) < Self.time(of: $1.value) }
                guard let oldest else { break }
                records[oldest.key] = nil
            }
            Self.save(records, key: key)
        }
    }

    private static func time(of record: [String: String]) -> TimeInterval {
        record["at"].flatMap { TimeInterval($0) } ?? 0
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
        private var records: [String: [String: [String: String]]] = [:]

        subscript(key: String) -> [String: [String: String]]? {
            get { self.lock.withLock { self.records[key] } }
            set { self.lock.withLock { self.records[key] = newValue } }
        }
    }

    /// Without a store, tests keep no record, so made-up tokens cannot affect other tests.
    @TaskLocal static var testStore: MemoryStore?
    #endif

    private static func load(key: String) -> [String: [String: String]] {
        #if DEBUG
        if let store = self.testStore { return store[key] ?? [:] }
        if KeychainTestSafety.shouldIsolateUserStateUnderTests() { return [:] }
        #endif
        return UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
    }

    private static func save(_ records: [String: [String: String]], key: String) {
        #if DEBUG
        if let store = self.testStore {
            store[key] = records
            return
        }
        if KeychainTestSafety.shouldIsolateUserStateUnderTests() { return }
        #endif
        UserDefaults.standard.set(records, forKey: key)
    }
}
