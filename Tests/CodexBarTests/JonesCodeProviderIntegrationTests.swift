import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct JonesCodeProviderIntegrationTests {
    @Test
    func `sixth Codex profile is labeled scoped and deduplicated without fleet promotion`() throws {
        let profiles = Self.parse("""
        {"providerInstances":{
            "codex_work":{"driver":"codex","displayName":"Team Codex",
                "config":{"homePath":"/fixture/accounts/work/.","binaryPath":"/fixture/bin/team-codex"}},
            "codex_z":{"driver":"codex","config":{"homePath":"/fixture/accounts/work"}}
        }}
        """)
        try JonesCodeProviderDiscovery.$discoveryOverride.withValue(profiles) {
            let fleet = ["malcolm", "jace", "umich", "steven", "wallace"].map { "/fixture/fleet/" + $0 }
            let observed = fleet.map {
                ObservedSystemCodexAccount(
                    email: URL(fileURLWithPath: $0).lastPathComponent + "@example.test",
                    codexHomePath: $0,
                    observedAt: Date())
            }
            let snapshot = CodexAccountReconciliationSnapshot(
                storedAccounts: [],
                activeStoredAccount: nil,
                liveSystemAccount: nil,
                profileHomeAccounts: observed,
                profileHomePaths: fleet + ["/fixture/accounts/work"],
                fleetProfileHomePaths: fleet,
                jonesCodeProfiles: profiles.codexByHome,
                matchingStoredAccountForLiveSystemAccount: nil,
                activeSource: .profileHome(path: "/fixture/accounts/work"),
                hasUnreadableAddedAccountStore: false)
            let projection = CodexVisibleAccountProjection.make(from: snapshot)
            let work = try #require(projection.menuAccounts.first { $0.menuDisplayName == "Team Codex" })
            #expect(projection.menuAccounts.count == 6)
            #expect(projection.menuActiveAccount?.id == work.id)
            #expect(work.systemPromotionTarget == nil)
            #expect(JonesAccountAggregate.codex(projection: projection, accounts: [])?.selectedCount == 6)

            let settings = Self.makeSettings()
            #expect(settings.codexAccountDisplayLabel(for: work) == "Team Codex")
            let environment = ProviderRegistry.makeEnvironment(
                base: [:],
                provider: .codex,
                settings: settings,
                tokenOverride: nil,
                codexActiveSourceOverride: work.selectionSource)
            #expect(environment["CODEX_HOME"] == "/fixture/accounts/work")
            #expect(environment["CODEX_CLI_PATH"] == "/fixture/bin/team-codex")
        }
    }

    @Test
    func `Claude selects custom profiles and recognizes matching legacy aliases`() throws {
        let profiles = Self.parse("""
        {"providerInstances":{
            "claudeAgent":{"driver":"claudeAgent","displayName":"Main Claude"},
            "claudeAgent_jace_claude":{"driver":"claudeAgent","displayName":"Jace Claude",
                "config":{"homePath":"~/.claude-t3/jace"}},
            "claudeAgent_work_claude":{"driver":"claudeAgent","displayName":"Work Claude",
                "config":{"homePath":"~/work","binaryPath":"~/bin/work-claude"},
                "environment":[{"name":"CLAUDE_SECURESTORAGE_CONFIG_DIR","value":"~/work-auth"}]}
        }}
        """)
        let discovery = ClaudeFleetProfileDiscovery.resolve(jonesCode: profiles, fleet: .missing, actualHome: Self.home)
        try ClaudeFleetProfileDiscovery.$discoveryOverride.withValue(discovery) {
            let settings = Self.makeSettings()
            let base = ["HOME": "/wrong", "CLAUDE_CONFIG_DIR": "/wrong"]
            let key = ClaudeNativeProfileSelection.selectionKey
            let automatic = settings.claudeNativeProfileEnvironment(base: base, hasTokenAccount: false)
            #expect(automatic[key] == "claudeAgent")
            #expect(automatic["CLAUDE_CONFIG_DIR"] == nil)
            #expect(ClaudeConfigPaths.keychainService(environment: automatic) == "Claude Code-credentials")
            #expect(settings.claudeNativeProfileEnvironment(base: base, hasTokenAccount: true) == base)
            settings.claudeUsageDataSource = .web
            #expect(settings.claudeNativeProfileEnvironment(base: base, hasTokenAccount: false) == base)
            settings.claudeUsageDataSource = .auto

            settings.claudeNativeProfileAlias = "default"
            #expect(settings.claudeNativeProfileEnvironment(base: base, hasTokenAccount: false) == automatic)
            settings.claudeNativeProfileAlias = "jace"
            let named = settings.claudeNativeProfileEnvironment(base: base, hasTokenAccount: false)
            #expect(named[key] == "claudeAgent_jace_claude")
            #expect(named["CLAUDE_CONFIG_DIR"] == "/fixture/home/.claude-t3/jace")
            let items = ClaudeNativeProfileMenuSelection.items(
                selectedAlias: "jace", discovery: discovery, label: settings.claudeNativeProfileDisplayLabel)
            #expect(items.prefix(3).map(\.title) == ["Main Claude", "Jace Claude", "Work Claude"])
            #expect(items.prefix(3).map(\.isChecked) == [false, true, false])
            #expect(items[2].action == .selectClaudeNativeProfile(alias: "claudeAgent_work_claude"))

            settings.claudeNativeProfileAlias = "claudeAgent_work_claude"
            let work = settings.claudeNativeProfileEnvironment(base: base, hasTokenAccount: false)
            #expect(work["CLAUDE_CONFIG_DIR"] == "/fixture/home/work")
            #expect(work["CLAUDE_SECURESTORAGE_CONFIG_DIR"] == "/fixture/home/work-auth")
            #expect(work["CLAUDE_CLI_PATH"] == "/fixture/home/bin/work-claude")
            #expect(ClaudeConfigPaths.keychainService(environment: work) !=
                ClaudeConfigPaths.keychainService(environment: named))
            let profile = try #require(discovery.profile(for: "claudeAgent_work_claude"))
            #expect(settings.claudeNativeProfileDisplayLabel(for: profile) == "Work Claude")
        }
    }

    @Test
    func `Jones Code Claude accepts an executable name on the scoped PATH`() {
        let profiles = Self.parse("""
        {"providerInstances":{"claudeAgent":{"driver":"claudeAgent","config":{"binaryPath":"true"}}}}
        """)
        let discovery = ClaudeFleetProfileDiscovery.resolve(jonesCode: profiles, fleet: .missing, actualHome: Self.home)
        let environment = ClaudeNativeProfileSelection.environment(
            base: ["PATH": "/usr/bin"], alias: "claudeAgent", discovery: discovery)
        #expect(ClaudeCLIResolver.resolvedBinaryPath(environment: environment, loginPATH: []) == "/usr/bin/true")
    }

    @Test
    func `Antigravity uses a selected isolated profile and respects explicit visibility`() throws {
        let profiles = Self.parse("""
        {"providerInstances":{
            "antigravity":{"driver":"antigravity","displayName":"Personal Google","enabled":true,
                "config":{"binaryPath":"/usr/bin/true"}},
            "antigravity_work":{"driver":"antigravity","displayName":"Work Google","enabled":true,
                "config":{"authMethod":"agent-platform","binaryPath":"agy"}}
        }}
        """)
        try JonesCodeProviderDiscovery.$discoveryOverride.withValue(profiles) {
            let settings = Self.makeSettings()
            let metadata = try #require(ProviderRegistry.shared.metadata[.antigravity])
            #expect(settings.isProviderEnabled(provider: .antigravity, metadata: metadata))
            #expect(settings.selectedAntigravityJonesCodeProfile?.displayName == "Personal Google")
            let environment = ProviderRegistry.makeEnvironment(
                base: ["GOOGLE_API_KEY": "fixture", "GEMINI_HOME": "/wrong"],
                provider: .antigravity,
                settings: settings,
                tokenOverride: nil)
            #expect(environment["GEMINI_HOME"] == profiles.antigravity.first?.geminiHomePath)
            #expect(environment["AGY_ACP_FORCE_FILE_STORAGE"] == "1")
            #expect(environment["GOOGLE_API_KEY"] == nil)
            #expect(environment["SSH_CONNECTION"] == "127.0.0.1 0 127.0.0.1 0")
            #expect(environment["ANTIGRAVITY_CLI_PATH"] == "/usr/bin/true")

            settings.selectAntigravityJonesCodeProfile("antigravity_work")
            #expect(settings.selectedAntigravityJonesCodeProfile?.displayName == "Work Google")
            let work = ProviderRegistry.makeEnvironment(
                base: [:], provider: .antigravity, settings: settings, tokenOverride: nil)
            #expect(work["GEMINI_HOME"] == profiles.antigravity.last?.geminiHomePath)
            #expect(work["SSH_CONNECTION"] == nil)
            #expect(work["ANTIGRAVITY_CLI_PATH"] == nil)
            settings.setProviderEnabled(provider: .antigravity, metadata: metadata, enabled: false)
            #expect(!settings.isProviderEnabled(provider: .antigravity, metadata: metadata))
        }
    }

    private static func makeSettings() -> SettingsStore {
        SettingsStore(
            userDefaults: InMemoryUserDefaults(),
            configStore: testConfigStore(suiteName: "JonesCodeProviderIntegrationTests-" + UUID().uuidString),
            codexCookieStore: InMemoryCookieHeaderStore(),
            claudeCookieStore: InMemoryCookieHeaderStore(),
            tokenAccountStore: InMemoryTokenAccountStore(),
            keychainAccessPolicy: SettingsStoreKeychainAccessPolicy(
                setDisabled: { _ in }, isExplicitlyDisabled: { true }),
            performInitialProviderDetection: false)
    }

    private static let home = URL(fileURLWithPath: "/fixture/home", isDirectory: true)

    private static func parse(_ json: String) -> JonesCodeProviderDiscovery.Profiles {
        JonesCodeProviderDiscovery.parse(
            data: Data(json.utf8), settingsURL: URL(fileURLWithPath: "/fixture/t3/settings.json"), home: self.home)
    }
}
