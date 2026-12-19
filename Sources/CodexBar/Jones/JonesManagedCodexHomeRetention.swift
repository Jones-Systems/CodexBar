import CodexBarCore
import Foundation

/// JONES(managed-home-retention): a managed home is released only after its last reference.
///
/// Saved records, Authfleet alias homes, Jones Code or configured profile homes, and the System Account's
/// `CODEX_HOME` can all name the same directory, including through symlinks. Cleanup therefore compares
/// symlink-resolved paths and retains any home that overlaps another reference.
@MainActor
struct JonesManagedCodexHomeRetention {
    let protectedHomePaths: @MainActor () -> [String]

    init(protectedHomePaths: @escaping @MainActor () -> [String] = Self.discoveredProtectedHomePaths) {
        self.protectedHomePaths = protectedHomePaths
    }

    func retains(_ home: URL, remainingAccounts: [ManagedCodexAccount]) -> Bool {
        let references = remainingAccounts.map(\.managedHomePath) + self.protectedHomePaths()
        return references.contains {
            JonesCodexFleetPromotionAdmission.overlaps(home, URL(fileURLWithPath: $0, isDirectory: true))
        }
    }

    /// Discovery consults only fleet and Jones Code metadata; both are disabled under tests. System homes are
    /// path-only and are named only where the existing Codex credential-file boundary permits that home.
    static func discoveredProtectedHomePaths() -> [String] {
        var paths = JonesCodexFleetPromotionAdmission.discoverHomePaths() ?? []
        paths += JonesCodeProviderDiscovery.discover().codexHomePaths
        return paths + self.systemHomePaths(environments: [ProcessInfo.processInfo.environment, [:]])
    }

    /// The System Account home for each environment (its `CODEX_HOME`, else the default `~/.codex`).
    static func systemHomePaths(environments: [[String: String]]) -> [String] {
        environments.compactMap { environment in
            let systemHome = CodexHomeScope.ambientHomeURL(env: environment)
            guard CodexCredentialFileAccess.permits(CodexAuthFingerprint.authFileURL(homePath: systemHome.path))
            else { return nil }
            return systemHome.path
        }
    }
}
