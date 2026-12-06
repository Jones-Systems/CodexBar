#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(CoreFoundation)
import CoreFoundation
#endif
import Foundation

public enum JonesCodeProviderDiscovery {
    public static let settingsPathKey = "CODEXBAR_JONES_CODE_SETTINGS_PATH"

    public struct CodexProfile: Equatable, Sendable {
        public let instanceId: String
        public let displayName: String
        public let homePath: String
        public let binaryPath: String?
        public var isDefaultInstance: Bool {
            // Provider-specific by design: identifies Jones Code's built-in Codex instance ID.
            self.instanceId == "codex"
        }

        public func cliEnvironment(base: [String: String]) -> [String: String] {
            guard let binaryPath else { return base }
            var environment = base
            environment["CODEX_CLI_PATH"] = binaryPath
            return environment
        }
    }

    public struct ClaudeProfile: Equatable, Sendable {
        public let instanceId: String
        public let displayName: String
        public let configDirectoryPath: String?
        public let secureStorageConfigDirectoryPath: String?
        public let binaryPath: String?
        public var isDefaultInstance: Bool {
            self.instanceId == "claudeAgent"
        }
    }

    public struct AntigravityProfile: Equatable, Sendable {
        public let instanceId: String
        public let displayName: String
        public let geminiHomePath: String
        public let binaryPath: String?
        public let authMethod: String
    }

    public struct Profiles: Equatable, Sendable {
        public fileprivate(set) var codex: [CodexProfile] = []
        public fileprivate(set) var claude: [ClaudeProfile] = []
        public fileprivate(set) var antigravity: [AntigravityProfile] = []
        /// An explicit disabled or denied Claude row must not be restored by fleet fallback.
        public fileprivate(set) var hasClaudeConfiguration = false

        public var codexByHome: [String: CodexProfile] {
            var result: [String: CodexProfile] = [:]
            for profile in self.codex {
                guard let path = CodexHomeScope.normalizedHomePath(profile.homePath), result[path] == nil else {
                    continue
                }
                result[path] = profile
            }
            return result
        }

        public func antigravityProfile(selectedID: String?) -> AntigravityProfile? {
            // Provider-specific by design: resolves the selected Jones Code Antigravity profile.
            self.antigravity.first { $0.instanceId == selectedID } ?? self.antigravity.first
        }
    }

    #if DEBUG
    @TaskLocal public static var discoveryOverride: Profiles?
    #endif

    public static func discover(
        settingsURL: URL? = nil,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment) -> Profiles
    {
        #if DEBUG
        if settingsURL == nil, let override = self.discoveryOverride { return override }
        #endif
        let overridePath = self.nonempty(environment[self.settingsPathKey])
        if settingsURL == nil, overridePath == nil,
           TestProcessSafety.isRunningUnderTests() ||
           ProcessInfo.processInfo.environment["CODEXBAR_TEST_CODEX_FILE_ISOLATION"] == "1"
        {
            return Profiles()
        }
        let url = settingsURL ?? overridePath.map {
            URL(fileURLWithPath: self.expandedPath($0, home: home))
        } ?? home.appendingPathComponent(".t3/userdata/settings.json")
        guard let data = try? Data(contentsOf: url) else { return Profiles() }
        return self.parse(data: data, settingsURL: url, home: home)
    }

    public static func parse(data: Data, settingsURL: URL, home: URL) -> Profiles {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let instances = root["providerInstances"] as? [String: Any] else { return Profiles() }
        var profiles = Profiles()
        // Provider-specific by design: Jones Code discovery maps only Codex, Claude, and Antigravity.
        let builtInNames = ["codex": "Codex", "claudeAgent": "Claude", "antigravity": "Antigravity"]
        // Dictionaries do not carry a selection order. Prefer the built-in instance, then exact IDs.
        let ids = instances.keys.sorted {
            let lhsBuiltIn = builtInNames[$0] != nil
            let rhsBuiltIn = builtInNames[$1] != nil
            return lhsBuiltIn == rhsBuiltIn ? $0 < $1 : lhsBuiltIn
        }
        for id in ids {
            guard let row = instances[id] as? [String: Any],
                  let driver = row["driver"] as? String, let providerName = builtInNames[driver] else { continue }
            if driver == "claudeAgent" { profiles.hasClaudeConfiguration = true }
            let config = row["config"] as? [String: Any] ?? [:]
            guard self.isEnabled(row: row, config: config, defaultEnabled: driver != "antigravity") else { continue }
            let name = self.nonempty(row["displayName"]) ?? (id == driver ? providerName : self.humanized(id))
            let binary = self.path(config["binaryPath"], home: home)
            switch driver {
            case "codex":
                let homePath = self.path(config["shadowHomePath"], home: home)
                    ?? self.path(config["homePath"], home: home)
                    ?? self.environmentPath("CODEX_HOME", row: row, home: home)
                    ?? home.appendingPathComponent(".codex").path
                profiles.codex.append(.init(instanceId: id, displayName: name, homePath: homePath, binaryPath: binary))
            case "claudeAgent":
                profiles.claude.append(.init(
                    instanceId: id,
                    displayName: name,
                    configDirectoryPath: self.path(config["homePath"], home: home)
                        ?? self.environmentPath("CLAUDE_CONFIG_DIR", row: row, home: home),
                    secureStorageConfigDirectoryPath: self.environmentPath(
                        ClaudeConfigPaths.secureStorageDirectoryEnvironmentKey, row: row, home: home, allowEmpty: true),
                    binaryPath: binary))
            default:
                let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
                let geminiHome = settingsURL.deletingLastPathComponent()
                    .appendingPathComponent("providers/antigravity").appendingPathComponent(digest)
                profiles.antigravity.append(.init(
                    instanceId: id,
                    displayName: name,
                    geminiHomePath: geminiHome.path,
                    binaryPath: binary,
                    authMethod: self.nonempty(config["authMethod"]) ?? "oauth-personal"))
            }
        }
        return profiles
    }

    private static func isEnabled(row: [String: Any], config: [String: Any], defaultEnabled: Bool) -> Bool {
        let enabled = self.bool(row["enabled"])
        let configEnabled = self.bool(config["enabled"])
        guard enabled != false, configEnabled != false, self.bool(row["usageAccess"]) != false,
              row["usageAccess"] as? String != "denied" else { return false }
        return enabled ?? configEnabled ?? defaultEnabled
    }

    private static func bool(_ value: Any?) -> Bool? {
        #if canImport(CoreFoundation)
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
        #else
        return value as? Bool
        #endif
    }

    private static func environmentPath(
        _ key: String, row: [String: Any], home: URL, allowEmpty: Bool = false) -> String?
    {
        let environment = row["environment"]
        let rawEntry: Any? = if let entries = environment as? [[String: Any]] {
            entries.last { $0["name"] as? String == key }
        } else {
            (environment as? [String: Any])?[key]
        }
        let value: Any?
        if let entry = rawEntry as? [String: Any] {
            guard self.bool(entry["sensitive"]) != true, self.bool(entry["valueRedacted"]) != true,
                  self.bool(entry["redacted"]) != true, entry["secret"] == nil, entry["secretRef"] == nil,
                  entry["secretReference"] == nil else { return nil }
            value = entry["value"]
        } else {
            value = rawEntry
        }
        // An explicit empty secure-storage override selects Claude's default Keychain service.
        if allowEmpty, let text = value as? String, text.isEmpty { return text }
        guard let value = self.nonempty(value),
              !["[redacted]", "<redacted>", "redacted", "••••", "****"].contains(value.lowercased()),
              !["op://", "secret://"].contains(where: value.lowercased().hasPrefix)
        else { return nil }
        return self.expandedPath(value, home: home)
    }

    private static func path(_ value: Any?, home: URL) -> String? {
        self.nonempty(value).map { self.expandedPath($0, home: home) }
    }

    private static func expandedPath(_ path: String, home: URL) -> String {
        if path == "~" { return home.path }
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))).path }
        return path
    }

    private static func nonempty(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, !text.contains("\0") else { return nil }
        return text
    }

    private static func humanized(_ id: String) -> String {
        let words = id.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .split(whereSeparator: { $0 == "_" || $0 == "-" || $0.isWhitespace })
        return words.isEmpty ? id : words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
