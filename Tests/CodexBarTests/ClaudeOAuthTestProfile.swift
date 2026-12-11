@testable import CodexBarCore

/// The credentials profile that Claude OAuth fixtures loading with `environment: [:]` select.
///
/// `ClaudeOAuthCredentialsStore` APIs and `CacheEntry` default to the ambient process environment. An inherited
/// `CLAUDE_CONFIG_DIR` or `CLAUDE_SECURESTORAGE_CONFIG_DIR`, which agent harnesses export, selects another profile.
/// Fixtures that load with `[:]` must seed and clear with `[:]` too. Read the identifier inside the fixture's
/// credentials URL override, because the profile hashes that URL.
enum ClaudeOAuthTestProfile {
    static var emptyEnvironmentIdentifier: String {
        ClaudeOAuthCredentialsStore.credentialsProfileIdentifier(environment: [:])
    }
}
