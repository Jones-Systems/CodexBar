import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

@MainActor
struct JonesCodeProviderIntegrationTests {
    @Test
    func `Jones Code roster excludes unrelated fleet homes and deduplicates a shared home`() throws {
        let profiles = Self.parse("""
        {"providerInstances":{
            "umich":{"driver":"codex","enabled":false,"config":{"homePath":"/fixture/fleet/umich"}},
            "wallace":{"driver":"codex","enabled":false,"config":{"homePath":"/fixture/fleet/wallace"}},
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
                jonesCode: profiles,
                matchingStoredAccountForLiveSystemAccount: nil,
                activeSource: .profileHome(path: "/fixture/accounts/work"),
                hasUnreadableAddedAccountStore: false)
            let projection = CodexVisibleAccountProjection.make(from: snapshot)
            let work = try #require(projection.menuAccounts.first { $0.menuDisplayName == "Team" })
            #expect(projection.menuAccounts == [work])
            #expect(projection.visibleAccounts == [work])
            #expect(projection.fleetProfileHomePaths.isEmpty)
            #expect(projection.systemAccountMenuAccounts.isEmpty)
            #expect(projection.menuActiveAccount?.id == work.id)
            #expect(work.systemPromotionTarget == nil)
            #expect(JonesAccountAggregate.codex(projection: projection, accounts: [])?.selectedCount == 1)

            let settings = Self.makeSettings()
            #expect(settings.codexAccountDisplayLabel(for: work) == "Team")
            settings.setAccountDisplayLabel(
                "Personal Codex",
                provider: .codex,
                profileIdentity: JonesAccountDisplayLabel.codexProfileIdentity(for: work))
            #expect(settings.codexAccountDisplayLabel(for: work) == "Personal Codex")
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

    @Test(arguments: [false, true])
    func `Codex presentation hides a matched Default and keeps named order and quota`(jaceActive: Bool) throws {
        let profiles = Self.parse("""
        {"providerInstances":{
            "steven":{"driver":"codex","displayName":"Steven Codex","config":{"homePath":"~/steven"}},
            "jace":{"driver":"codex","displayName":"Jace Codex","config":{"homePath":"~/jace"}},
            "malcolm":{"driver":"codex","displayName":"Malcolm Codex","config":{"homePath":"~/malcolm"}},
            "codex":{"driver":"codex","displayName":"Default Codex"}
        }}
        """)
        let observed = profiles.codexHomePaths.map { path in
            let name = path.hasSuffix("/.codex") ? "malcolm" : URL(fileURLWithPath: path).lastPathComponent
            return ObservedSystemCodexAccount(
                email: name + "@example.test",
                workspaceAccountID: name,
                authFingerprint: String(repeating: "a", count: 64),
                codexHomePath: path,
                observedAt: Date())
        }
        let active: CodexActiveSource = jaceActive ? .profileHome(path: "/fixture/home/jace") : .liveSystem
        let snapshot = CodexAccountReconciliationSnapshot(
            storedAccounts: [],
            activeStoredAccount: nil,
            liveSystemAccount: observed.first,
            profileHomeAccounts: Array(observed.dropFirst().reversed()),
            fleetProfileHomePaths: ["/fixture/home/malcolm", "/fixture/home/jace", "/fixture/home/disabled"],
            jonesCode: profiles,
            matchingStoredAccountForLiveSystemAccount: nil,
            activeSource: active,
            hasUnreadableAddedAccountStore: false)
        let projection = CodexVisibleAccountProjection.make(from: snapshot)
        let expected = ["Steven", "Jace", "Malcolm"]
        #expect(projection.visibleAccounts.map(\.displayName) == ["Default"] + expected)
        #expect(projection.menuAccounts.map(\.displayName) == expected)
        #expect(projection.systemAccountMenuAccounts.map(\.displayName) == ["Jace", "Malcolm"])
        #expect(projection.systemAccountMenuAccounts.allSatisfy { $0.systemPromotionTarget != nil })
        #expect(projection.systemAccountMenuLiveAccount?.displayName == "Malcolm")
        let selected = try #require(projection.menuActiveAccount)
        let selectedName = jaceActive ? "Jace" : "Malcolm"
        #expect(selected.displayName == selectedName)
        #expect(selected.systemPromotionTarget != nil)
        let live = try #require(projection.visibleAccounts.first { $0.id == projection.liveVisibleAccountID })
        #expect(live.selectionSource == .liveSystem)
        #expect((projection.activeVisibleAccountID == live.id) == !jaceActive)

        let snapshotBySource = projection.visibleAccounts.map {
            CodexAccountUsageSnapshot(
                account: $0,
                snapshot: UsageSnapshot(
                    primary: RateWindow(
                        usedPercent: $0.displayName == "Malcolm" ? 40 : 20,
                        windowMinutes: 300,
                        resetsAt: nil,
                        resetDescription: nil),
                    secondary: nil,
                    updatedAt: Date()),
                error: nil,
                sourceLabel: $0.displayName)
        }
        let cachedSnapshots = snapshotBySource.filter { $0.account.displayName != "Malcolm" }
        let display = CodexAccountMenuDisplay(
            accounts: projection.menuAccounts,
            snapshots: projection.menuSnapshots(matching: projection.menuAccounts, in: cachedSnapshots),
            activeVisibleAccountID: selected.id,
            layout: .stacked)
        let rows = StatusItemController.projectedCodexAccounts(display: display)
        #expect(rows.map(\.displayLabel) == expected)
        #expect(rows.filter(\.isActive).map(\.displayLabel) == [selectedName])
        #expect(rows.last?.snapshot?.primary?.remainingPercent == 80)
        let aggregate = try #require(JonesAccountAggregate.codex(projection: projection, accounts: rows))
        #expect(aggregate.selectedCount == 3)
        #expect(aggregate.reportingCount == 3)
        #expect(!aggregate.isPartial)
        #expect(aggregate.summedRemainingPercent == 240)
        let preferred = projection.menuSnapshots(matching: projection.menuAccounts, in: snapshotBySource)
        #expect(preferred.last?.sourceLabel == "Malcolm")
        #expect(preferred.last?.snapshot?.primary?.remainingPercent == 60)
        let failedLive = CodexAccountUsageSnapshot(
            account: live, snapshot: cachedSnapshots.first?.snapshot, error: "401 Unauthorized", sourceLabel: "Default")
        let afterLiveError = projection.menuSnapshots(matching: projection.menuAccounts, in: [failedLive])
        #expect(afterLiveError.isEmpty)

        let settings = Self.makeSettings()
        settings.updateProviderConfig(provider: .codex) { $0.codexAccountOrder = ["profile:/fixture/home/malcolm"] }
        let store = UsageStore(
            fetcher: UsageFetcher(),
            browserDetection: BrowserDetection(cacheTTL: 0),
            settings: settings,
            startupBehavior: .testing)
        #expect(store.limitedCodexVisibleAccounts(
            projection.menuAccounts, activeVisibleAccountID: selected.id).map(\.displayName) == expected)
    }

    @Test(arguments: ["unrecognized", "ambiguous", "unresolved", "no promotion target"])
    func `Default stays in the system menu unless its unique match can be promoted`(scenario: String) {
        let profiles = Self.parse("""
        {"providerInstances":{
            "malcolm":{"driver":"codex","displayName":"Malcolm Codex","config":{"homePath":"~/malcolm"}},
            "jace":{"driver":"codex","displayName":"Jace Codex","config":{"homePath":"~/jace"}},
            "codex":{"driver":"codex","displayName":"Default Codex"}
        }}
        """)
        let liveEmail = switch scenario {
        case "unrecognized": "unrecognized@example.test"
        case "unresolved": ""
        default: " MALCOLM@example.test "
        }
        let live = Self.observedCodexAccount(
            home: ".codex", email: liveEmail, workspace: scenario == "unresolved" ? nil : " SHARED ")
        let malcolm = Self.observedCodexAccount(home: "malcolm", email: "malcolm@example.test", workspace: "shared")
        let jace = Self.observedCodexAccount(
            home: "jace", email: scenario == "ambiguous" ? malcolm.email : "jace@example.test", workspace: "shared")
        let projection = CodexVisibleAccountProjection.make(from: CodexAccountReconciliationSnapshot(
            storedAccounts: [],
            activeStoredAccount: nil,
            liveSystemAccount: live,
            profileHomeAccounts: [malcolm, jace],
            fleetProfileHomePaths: scenario == "no promotion target" ? [jace.codexHomePath] : [
                malcolm.codexHomePath, jace.codexHomePath,
            ],
            jonesCode: profiles,
            matchingStoredAccountForLiveSystemAccount: nil,
            activeSource: .liveSystem,
            hasUnreadableAddedAccountStore: false))

        if scenario == "no promotion target" {
            #expect(projection.menuAccounts.map(\.displayName) == ["Malcolm", "Jace"])
            #expect(projection.menuActiveAccount?.displayName == "Malcolm")
            #expect(projection.systemAccountMenuAccounts.map(\.displayName) == ["Default", "Jace"])
        } else {
            #expect(projection.menuAccounts.map(\.displayName) == ["Default", "Malcolm", "Jace"])
            #expect(projection.menuActiveAccount?.displayName == "Default")
            #expect(projection.systemAccountMenuAccounts.map(\.displayName) == ["Default", "Malcolm", "Jace"])
        }
        #expect(projection.systemAccountMenuLiveAccount?.displayName == "Default")
    }

    @Test
    func `an entirely disabled Codex roster stays empty even with fleet and live accounts`() {
        let profiles = Self.parse(#"{"providerInstances":{"umich":{"driver":"codex","enabled":false}}}"#)
        let fleetHome = "/fixture/home/fleet/umich"
        let observed = ObservedSystemCodexAccount(
            email: "disabled@example.test", codexHomePath: fleetHome, observedAt: Date())
        let snapshot = CodexAccountReconciliationSnapshot(
            storedAccounts: [],
            activeStoredAccount: nil,
            liveSystemAccount: observed,
            profileHomeAccounts: [observed],
            fleetProfileHomePaths: [fleetHome],
            jonesCode: profiles,
            matchingStoredAccountForLiveSystemAccount: nil,
            activeSource: .liveSystem,
            hasUnreadableAddedAccountStore: false)
        let projection = CodexVisibleAccountProjection.make(from: snapshot)
        #expect(projection.hasJonesCodeConfiguration)
        #expect(projection.visibleAccounts.isEmpty)
        #expect(projection.menuAccounts.isEmpty)
        #expect(projection.systemAccountMenuAccounts.isEmpty)
        #expect(projection.omitsSummary)
        #expect(JonesAccountAggregate.codex(projection: projection, accounts: []) == nil)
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
            #expect(items.prefix(3).map(\.title) == ["Main", "Jace", "Work"])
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
            #expect(settings.claudeNativeProfileDisplayLabel(for: profile) == "Work")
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
    func `Claude fallback skips a wrapper symlink on PATH`() throws {
        let profiles = Self.parse("""
        {"providerInstances":{"claudeAgent":{"driver":"claudeAgent","config":{"binaryPath":"claude-fleet-default"}}}}
        """)
        let discovery = ClaudeFleetProfileDiscovery.resolve(jonesCode: profiles, fleet: .missing, actualHome: Self.home)
        let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let shim = root.appendingPathComponent("shim", isDirectory: true)
        let native = root.appendingPathComponent("native", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in [shim, native] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let wrapper = shim.appendingPathComponent("claude-fleet-default")
        let executable = native.appendingPathComponent("claude")
        for file in [wrapper, executable] {
            try Data("fixture".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        try FileManager.default.createSymbolicLink(
            at: shim.appendingPathComponent("claude"),
            withDestinationURL: wrapper)
        let environment = ClaudeNativeProfileSelection.environment(
            base: ["PATH": shim.path + ":" + native.path], alias: "claudeAgent", discovery: discovery)
        #expect(environment["CLAUDE_CLI_PATH"] == nil)
        #expect(ClaudeCLIResolver.resolvedBinaryPath(environment: environment, loginPATH: []) == executable.path)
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

    @Test
    func `Antigravity profile switch retires an in-flight refresh and its published quota`() throws {
        let profiles = Self.parse("""
        {"providerInstances":{
            "antigravity":{"driver":"antigravity","displayName":"Personal Google","enabled":true},
            "antigravity_work":{"driver":"antigravity","displayName":"Work Google","enabled":true}
        }}
        """)
        try JonesCodeProviderDiscovery.$discoveryOverride.withValue(profiles) {
            let settings = Self.makeSettings()
            let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let environment = ["HOME": root.path, "XDG_CONFIG_HOME": root.appendingPathComponent(".config").path]
            let store = UsageStore(
                fetcher: UsageFetcher(environment: environment),
                browserDetection: BrowserDetection(cacheTTL: 0),
                settings: settings,
                startupBehavior: .testing,
                environmentBase: environment)
            let runtime = AntigravityProviderRuntime()
            let id = UsageProvider.antigravity.instanceID
            runtime.reconcileProfile(settings: settings, store: store)

            let window = RateWindow(usedPercent: 40, windowMinutes: 300, resetsAt: nil, resetDescription: nil)
            store.snapshots[id] = UsageSnapshot(primary: window, secondary: nil, updatedAt: Date())
            let request = store.providerRefreshCoordinator.beginReplacingRequest(for: id)
            defer { store.providerRefreshCoordinator.complete(request.state, for: id, retryRequired: false) }

            // An unchanged selection keeps the in-flight refresh and the published quota.
            runtime.reconcileProfile(settings: settings, store: store)
            #expect(store.snapshots[id] != nil)
            #expect(store.providerRefreshCoordinator.isCurrent(request.generation, for: id))

            settings.selectAntigravityJonesCodeProfile("antigravity_work")
            runtime.reconcileProfile(settings: settings, store: store)
            #expect(store.snapshots[id] == nil)
            #expect(!store.providerRefreshCoordinator.isCurrent(request.generation, for: id))
            let work = ProviderRegistry.makeEnvironment(
                base: [:], provider: .antigravity, settings: settings, tokenOverride: nil)
            #expect(work["GEMINI_HOME"] == profiles.antigravity.last?.geminiHomePath)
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

    private static func observedCodexAccount(home: String, email: String, workspace: String?)
        -> ObservedSystemCodexAccount
    {
        ObservedSystemCodexAccount(
            email: email,
            workspaceAccountID: workspace,
            authFingerprint: String(repeating: "a", count: 64),
            codexHomePath: self.home.appendingPathComponent(home).path,
            observedAt: Date())
    }

    private static func parse(_ json: String) -> JonesCodeProviderDiscovery.Profiles {
        JonesCodeProviderDiscovery.parse(
            data: Data(json.utf8), settingsURL: URL(fileURLWithPath: "/fixture/t3/settings.json"), home: self.home)
    }
}
