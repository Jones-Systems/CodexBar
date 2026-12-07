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
        #expect(profiles.map(\.instanceId) == ["codex", "codex_Work", "codex_work", "codex_spare"])
        #expect(profiles.map(\.homePath) == [
            "/fixture/home/shadow", "/fixture/home/work", "/fixture/home/other", "/fixture/home/.codex",
        ])
        let main = try #require(profiles.first)
        #expect(main.isDefaultInstance)
        #expect(main.displayName == "Main")
        #expect(main.binaryPath == "/fixture/home/bin/codex")
        #expect(profiles[3].displayName == "Spare")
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
        #expect(work.displayName == "Work")
    }

    @Test(arguments: [false, true])
    func `root instance order follows file order and pins each enabled built-in`(reversed: Bool) {
        let rows = [
            #"""
            "st\u0065ven":{"driver":"codex","config":{"nested":[{"jace":"\"codex\": {}"},true,15]}}
            """#,
            #"""
            "ja\"ce":{"driver":"codex","displayName":"Jace"}
            """#,
            #"""
            "claudeAgent_z":{"driver":"claudeAgent"},"antigravity_z":{"driver":"antigravity","enabled":true}
            """#,
            #"""
            "codex":{"driver":"codex"},"claudeAgent":{"driver":"claudeAgent"},
            "antigravity":{"driver":"antigravity","enabled":true}
            """#,
            #"""
            "malcolm":{"driver":"codex"},"claudeAgent_a":{"driver":"claudeAgent"},
            "antigravity_a":{"driver":"antigravity","enabled":true}
            """#,
        ]
        let members = reversed ? Array(rows.reversed()) : rows
        let profiles = self.parse("""
        {"nested":{"providerInstances":{"wrong":{"driver":"codex"}}},
            "providerInst\\u0061nces":{\(members.joined(separator: ","))},"other":[{"name":"providerInstances"}]}
        """)
        #expect(profiles.codex.map(\.instanceId) == (reversed
                ? ["codex", "malcolm", "ja\"ce", "steven"] : ["codex", "steven", "ja\"ce", "malcolm"]))
        #expect(profiles.claude.map(\.instanceId) == (reversed
                ? ["claudeAgent", "claudeAgent_a", "claudeAgent_z"] : [
                    "claudeAgent",
                    "claudeAgent_z",
                    "claudeAgent_a",
                ]))
        #expect(profiles.antigravity.map(\.instanceId) == (reversed
                ? ["antigravity", "antigravity_a", "antigravity_z"] : [
                    "antigravity",
                    "antigravity_z",
                    "antigravity_a",
                ]))
    }

    @Test
    func `disabled rows still establish configuration for each driver`() {
        let profiles = self.parse("""
        {"providerInstances":{
            "codex":{"driver":"codex","enabled":false},
            "claudeAgent":{"driver":"claudeAgent","usageAccess":"denied"},
            "antigravity":{"driver":"antigravity","config":{"enabled":false}}
        }}
        """)
        #expect(profiles.hasCodexConfiguration && profiles.hasClaudeConfiguration && profiles
            .hasAntigravityConfiguration)
        #expect(profiles.codex.isEmpty && profiles.claude.isEmpty && profiles.antigravity.isEmpty)
    }

    @Test
    func `display names remove provider words while preserving names and casing`() {
        let profiles = self.parse("""
        {"providerInstances":{
            "codex":{"driver":"codex","displayName":" Codex "},
            "malcolm":{"driver":"codex","displayName":"Malcolm Codex"},
            "steven":{"driver":"codex","displayName":"Steven-cOdEx"},
            "jace":{"driver":"codex","displayName":"Jace / (Codex)"},
            "compound":{"driver":"codex","displayName":"Codexter"},
            "claudeAgent":{"driver":"claudeAgent","displayName":"Claude"},
            "claude_jace":{"driver":"claudeAgent","displayName":"Jace Claude"},
            "claudeAgent_umich_claude":{"driver":"claudeAgent","displayName":"Umich Claude",
                "config":{"homePath":"~/.claude-t3/umich"}},
            "antigravity":{"driver":"antigravity","enabled":true,"displayName":"Antigravity"},
            "antigravity_work":{"driver":"antigravity","enabled":true,"displayName":"Antigravity Work"}
        }}
        """)
        #expect(profiles.codex.map(\.displayName) == ["Codex", "Malcolm", "Steven", "Jace", "Codexter"])
        #expect(profiles.claude.map(\.displayName) == ["Claude", "Jace", "Umich"])
        #expect(profiles.claude.last?.instanceId == "claudeAgent_umich_claude")
        #expect(profiles.claude.last?.configDirectoryPath == "/fixture/home/.claude-t3/umich")
        #expect(profiles.antigravity.map(\.displayName) == ["Antigravity", "Antigravity Work"])
    }

    @Test
    func `Claude wrappers use matching native enrollment or scoped executable lookup`() {
        let profiles = self.parse("""
        {"providerInstances":{
            "claudeAgent":{"driver":"claudeAgent","config":{"binaryPath":"~/bin/claude-fleet-default"}},
            "renamed_jace":{"driver":"claudeAgent","config":{"homePath":"~/.claude-t3/jace",
                "binaryPath":"~/.local/share/auth-fleet/bin/claude-fleet-jace"}},
            "custom_path":{"driver":"claudeAgent","config":{"homePath":"~/.claude-t3/jace",
                "binaryPath":"/opt/custom/bin/claude"}},
            "new":{"driver":"claudeAgent","config":{"homePath":"~/new","binaryPath":"claude-fleet-new"},
                "environment":{"CLAUDE_SECURESTORAGE_CONFIG_DIR":"~/secure"}}
        }}
        """)
        let fleet = ClaudeFleetProfileDiscovery.parse(data: Data("""
        {"schema":"host-tooling.auth-fleet-binding/v1","home":"/fixture/home","accounts":[
            {"provider":"claude","alias":"default","store":"claude-keychain","native_cli":"/fixture/bin/claude"},
            {"provider":"claude","alias":"jace","store":"claude-keychain","native_cli":"/fixture/bin/jace-claude",
                "config_dir":"/fixture/home/.claude-t3/jace"}
        ]}
        """.utf8), actualHome: self.home)
        let matched = ClaudeFleetProfileDiscovery.resolve(jonesCode: profiles, fleet: fleet, actualHome: self.home)
        let missing = ClaudeFleetProfileDiscovery.resolve(jonesCode: profiles, fleet: .missing, actualHome: self.home)
        let base = ["HOME": "/unexpected", "CLAUDE_CLI_PATH": "/unexpected/claude"]
        let standard = ClaudeNativeProfileSelection.environment(base: base, alias: "claudeAgent", discovery: matched)
        #expect(standard["CLAUDE_CLI_PATH"] == "/fixture/bin/claude")
        #expect(standard["HOME"] == "/fixture/home")
        #expect(standard["CLAUDE_CONFIG_DIR"] == nil)
        #expect(matched.profile(for: "renamed_jace")?.nativeCLI == "/fixture/bin/jace-claude")
        #expect(matched.profile(for: "custom_path")?.nativeCLI == "/opt/custom/bin/claude")
        #expect(missing.profile(for: "claudeAgent")?.nativeCLI == nil)
        #expect(missing.profile(for: "renamed_jace")?.nativeCLI == nil)
        let new = ClaudeNativeProfileSelection.environment(base: base, alias: "new", discovery: matched)
        #expect(new["CLAUDE_CLI_PATH"] == nil)
        #expect(new["CLAUDE_CONFIG_DIR"] == "/fixture/home/new")
        #expect(new["CLAUDE_SECURESTORAGE_CONFIG_DIR"] == "/fixture/home/secure")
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
