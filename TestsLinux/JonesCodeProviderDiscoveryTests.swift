import CodexBarCore
import Foundation
import Testing

struct JonesCodeProviderDiscoveryTests {
    private let home = URL(fileURLWithPath: "/fixture/home", isDirectory: true)
    private let settings = URL(fileURLWithPath: "/fixture/t3/settings.json")

    @Test
    func `Codex discovery preserves case and prefers the shadow home`() throws {
        let profiles = self.parse("""
        {"providerInstances":{
            "codex":{"driver":"codex","displayName":"  Main Codex  ",
                "config":{"shadowHomePath":"~/shadow","homePath":"~/direct","binaryPath":"~/bin/codex"},
                "environment":[{"name":"CODEX_HOME","value":"~/env"}]},
            "codex_Work":{"driver":"codex","config":{"homePath":"~/work"}},
            "codex_work":{"driver":"codex","environment":{"CODEX_HOME":"~/other"}},
            "codex_spare":{"driver":"codex","displayName":"  "},
            "disabled":{"driver":"codex","enabled":false,"config":{"enabled":true}},
            "disabled_config":{"driver":"codex","enabled":true,"config":{"enabled":false}},
            "denied":{"driver":"codex","usageAccess":"denied"},
            "denied_bool":{"driver":"codex","usageAccess":false},
            "other":{"driver":"Codex","enabled":true}
        }}
        """).codex
        #expect(profiles.map(\.instanceId) == ["codex", "codex_Work", "codex_spare", "codex_work"])
        #expect(profiles.map(\.homePath) == [
            "/fixture/home/shadow", "/fixture/home/work", "/fixture/home/.codex", "/fixture/home/other",
        ])
        let main = try #require(profiles.first)
        #expect(main.isDefaultInstance)
        #expect(main.displayName == "Main Codex")
        #expect(main.binaryPath == "/fixture/home/bin/codex")
        #expect(profiles[2].displayName == "Codex Spare")
    }

    @Test
    func `Claude honors explicit configuration and strips protected environment entries`() throws {
        let result = self.parse("""
        {"providerInstances":{
            "claudeAgent":{"driver":"claudeAgent","config":{"homePath":"    "},
                "environment":[{"name":"CLAUDE_CONFIG_DIR","value":"~/private","sensitive":true}]},
            "claudeAgent_redacted":{"driver":"claudeAgent",
                "environment":[{"name":"CLAUDE_CONFIG_DIR","value":"~/private","valueRedacted":true}]},
            "claudeAgent_reference":{"driver":"claudeAgent","environment":[
                {"name":"CLAUDE_CONFIG_DIR","value":"~/private","secret":{"kind":"secret-reference"}},
                {"name":"CLAUDE_SECURESTORAGE_CONFIG_DIR","value":"[REDACTED]"}]},
            "claudeAgent_work":{"driver":"claudeAgent","displayName":"Work Claude",
                "config":{"homePath":"~/.claude","binaryPath":"~/bin/claude"},
                "environment":[{"name":"CLAUDE_CONFIG_DIR","value":"~/ignored"},
                    {"name":"CLAUDE_SECURESTORAGE_CONFIG_DIR","value":"~/secure"}]},
            "claudeAgent_env":{"driver":"claudeAgent","environment":{
                "CLAUDE_CONFIG_DIR":{"value":"~","sensitive":false},"CLAUDE_SECURESTORAGE_CONFIG_DIR":""}}
        }}
        """)
        let byID = Dictionary(uniqueKeysWithValues: result.claude.map { ($0.instanceId, $0) })
        let standard = try #require(byID["claudeAgent"])
        #expect(standard.isDefaultInstance)
        #expect(standard.displayName == "Claude")
        #expect(standard.configDirectoryPath == nil)
        #expect(byID["claudeAgent_env"]?.configDirectoryPath == "/fixture/home")
        #expect(byID["claudeAgent_env"]?.secureStorageConfigDirectoryPath == "")
        #expect(byID["claudeAgent_redacted"]?.configDirectoryPath == nil)
        #expect(byID["claudeAgent_reference"]?.configDirectoryPath == nil)
        #expect(byID["claudeAgent_reference"]?.secureStorageConfigDirectoryPath == nil)
        let work = try #require(byID["claudeAgent_work"])
        #expect(work.configDirectoryPath == "/fixture/home/.claude")
        #expect(work.secureStorageConfigDirectoryPath == "/fixture/home/secure")
        #expect(work.binaryPath == "/fixture/home/bin/claude")
        #expect(work.displayName == "Work Claude")
    }

    @Test
    func `Claude legacy aliases require their original configuration authority`() {
        let fleet = ClaudeFleetProfileDiscovery.parse(data: Data("""
        {"schema":"host-tooling.auth-fleet-binding/v1","home":"/fixture/home","accounts":[
            {"provider":"claude","alias":"default","store":"claude-keychain","native_cli":"/fixture/bin/claude"}
        ]}
        """.utf8), actualHome: self.home)
        let missing = ClaudeFleetProfileDiscovery.resolve(
            jonesCode: self.parse("{}"), fleet: fleet, actualHome: self.home)
        #expect(missing.profile(for: "default")?.nativeCLI == "/fixture/bin/claude")
        let matching = ClaudeFleetProfileDiscovery.resolve(
            jonesCode: self.parse(#"{"providerInstances":{"claudeAgent":{"driver":"claudeAgent"}}}"#),
            fleet: fleet,
            actualHome: self.home)
        #expect(matching.profile(for: "default")?.alias == "claudeAgent")
        #expect(matching.profile(for: "claudeAgent")?.nativeCLI == "/fixture/bin/claude")
        let scoped = ClaudeFleetProfileDiscovery.resolve(
            jonesCode: self.parse("""
            {"providerInstances":{"claudeAgent":{"driver":"claudeAgent","config":{"homePath":"~/.claude"}}}}
            """),
            fleet: fleet,
            actualHome: self.home)
        #expect(scoped.profile(for: "default") == nil)
        #expect(scoped.profile(for: "claudeAgent")?.configDirectory == "/fixture/home/.claude")
        let denied = ClaudeFleetProfileDiscovery.resolve(
            jonesCode: self.parse("""
            {"providerInstances":{"claudeAgent":{"driver":"claudeAgent","usageAccess":"denied"}}}
            """),
            fleet: fleet,
            actualHome: self.home)
        #expect(denied.profiles.isEmpty)
    }

    @Test
    func `Antigravity defaults disabled and derives the exact instance SHA-256 home`() throws {
        let profiles = self.parse("""
        {"providerInstances":{
            "antigravity":{"driver":"antigravity","enabled":true},
            "antigravity_work":{"driver":"antigravity","config":{
                "enabled":true,"authMethod":"agent-platform","binaryPath":"/fixture/bin/agy"}},
            "disabled":{"driver":"antigravity"},
            "disabled_config":{"driver":"antigravity","enabled":true,"config":{"enabled":false}}
        }}
        """).antigravity
        #expect(profiles.map(\.instanceId) == ["antigravity", "antigravity_work"])
        #expect(profiles.first?.authMethod == "oauth-personal")
        #expect(profiles.first?.displayName == "Antigravity")
        let work = try #require(profiles.last)
        #expect(work.geminiHomePath == "/fixture/t3/providers/antigravity/" +
            "3cf4cd39b2f0203a397b9a66f80d5406e109c29014cf36da8ebec39e25e9979e")
        #expect(work.authMethod == "agent-platform")
        #expect(work.binaryPath == "/fixture/bin/agy")
    }

    @Test
    func `discovery accepts an override and handles missing or malformed settings`() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = root.appendingPathComponent("settings.json")
        let override = [JonesCodeProviderDiscovery.settingsPathKey: "~/settings.json"]
        #expect(JonesCodeProviderDiscovery.discover(settingsURL: settings).codex.isEmpty)
        try Data(#"{"providerInstances":{"codex":{"driver":"codex"}}}"#.utf8).write(to: settings)
        let result = JonesCodeProviderDiscovery.discover(home: root, environment: override)
        #expect(result.codex.first?.homePath == root.appendingPathComponent(".codex").path)
        #expect(self.parse("{}").codex.isEmpty)
        #expect(self.parse("{").claude.isEmpty)
        #expect(self.parse(#"{"providerInstances":[]}"#).antigravity.isEmpty)
    }

    private func parse(_ json: String) -> JonesCodeProviderDiscovery.Profiles {
        JonesCodeProviderDiscovery.parse(data: Data(json.utf8), settingsURL: self.settings, home: self.home)
    }
}
