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

        func nativeCLI(enrolledCLI: String?) -> String? {
            if let binaryPath, !Self.isFleetWrapper(binaryPath) { return binaryPath }
            if let enrolledCLI, !Self.isFleetWrapper(enrolledCLI) { return enrolledCLI }
            // An unset CLI override lets the source planner resolve the native executable.
            return nil
        }

        static func isFleetWrapper(_ path: String) -> Bool {
            URL(fileURLWithPath: path).lastPathComponent.hasPrefix("claude-fleet-")
                || path.contains("/auth-fleet/bin/claude-fleet-")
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
        // A disabled or denied row still establishes Jones Code as the roster authority.
        public fileprivate(set) var hasCodexConfiguration = false
        public fileprivate(set) var hasClaudeConfiguration = false
        public fileprivate(set) var hasAntigravityConfiguration = false

        public var codexHomePaths: [String] {
            var seen: Set<String> = []
            return self.codex.compactMap { profile in
                guard let path = CodexHomeScope.normalizedHomePath(profile.homePath), seen.insert(path).inserted
                else { return nil }
                return path
            }
        }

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
        return self.parse(
            instances: instances,
            ids: Self.orderedInstanceIDs(in: data),
            settingsURL: settingsURL,
            home: home)
    }

    private static func parse(
        instances: [String: Any], ids: [String], settingsURL: URL, home: URL) -> Profiles
    {
        var profiles = Profiles()
        // Provider-specific by design: Jones Code discovery maps only Codex, Claude, and Antigravity.
        let builtInNames = ["codex": "Codex", "claudeAgent": "Claude", "antigravity": "Antigravity"]
        let isBuiltIn: (String) -> Bool = { id in
            (instances[id] as? [String: Any])?["driver"] as? String == id
        }
        for id in ids.filter(isBuiltIn) + ids.filter({ !isBuiltIn($0) }) {
            guard let row = instances[id] as? [String: Any],
                  let driver = row["driver"] as? String, let providerName = builtInNames[driver] else { continue }
            switch driver {
            case "codex": profiles.hasCodexConfiguration = true
            case "claudeAgent": profiles.hasClaudeConfiguration = true
            default: profiles.hasAntigravityConfiguration = true
            }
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
                profiles.codex.append(.init(
                    instanceId: id,
                    displayName: self.displayName(name, removing: providerName),
                    homePath: homePath,
                    binaryPath: binary))
            case "claudeAgent":
                profiles.claude.append(.init(
                    instanceId: id,
                    displayName: self.displayName(name, removing: providerName),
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

    private static func displayName(_ name: String, removing providerName: String) -> String {
        let wordCharacters = #"\p{L}\p{M}\p{N}"#
        let separators = #"[\s\p{P}]*"#
        let word = NSRegularExpression.escapedPattern(for: providerName)
        let wholeWord = "(?<![\(wordCharacters)])\(word)(?![\(wordCharacters)])"
        let pattern = "\(separators)(?:\(wholeWord)\(separators))+"
        let trimmed = name.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    /// Foundation validates and decodes the values. This pass only recovers object member order.
    private static func orderedInstanceIDs(in data: Data) -> [String] {
        let bytes = Array(data)
        let decoder = JSONDecoder()
        var index = 0
        var depth = 0
        var instancesDepth: Int?
        var ids: [String] = []
        var seen: Set<String> = []

        func skipWhitespace() {
            while index < bytes.count, [9, 10, 13, 32].contains(bytes[index]) {
                index += 1
            }
        }

        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case 123, 91: depth += 1 // { or [
            case 125, 93: // } or ]
                if depth == instancesDepth { return ids }
                depth -= 1
            case 34: // Quoted key or string value
                let start = index - 1
                while index < bytes.count, bytes[index] != 34 {
                    index += bytes[index] == 92 ? 2 : 1
                }
                guard index < bytes.count else { return [] }
                index += 1
                let end = index
                guard depth == 1 || depth == instancesDepth else { continue }
                skipWhitespace()
                guard index < bytes.count, bytes[index] == 58,
                      let key = try? decoder.decode(String.self, from: Data(bytes[start..<end])) else { continue }
                if depth == instancesDepth {
                    if seen.insert(key).inserted { ids.append(key) }
                } else if key == "providerInstances" {
                    index += 1
                    skipWhitespace()
                    if index < bytes.count, bytes[index] == 123 { instancesDepth = depth + 1 }
                }
            default: break
            }
        }
        return ids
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
