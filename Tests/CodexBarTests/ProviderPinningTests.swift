import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
@Suite(.serialized)
struct ProviderPinningTests {
    private func makeSwitcher(
        pinned: ProviderInstanceID? = nil,
        onSelect: @escaping (ProviderSwitcherSelection) -> Void = { _ in },
        onPinChange: @escaping (ProviderInstanceID?) -> Void) -> ProviderSwitcherView
    {
        ProviderSwitcherView(
            providers: [.codex, .claude, .antigravity],
            selected: .provider(.codex),
            includesOverview: true,
            width: 320,
            showsIcons: true,
            iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
            weeklyRemainingProvider: { _ in 50 },
            pinnedProvider: pinned,
            onPinChange: onPinChange,
            onSelect: onSelect)
    }

    private func enable(_ providers: [UsageProvider], in settings: SettingsStore) throws {
        for provider in providers {
            let metadata = try #require(ProviderRegistry.shared.metadata[provider])
            settings.setProviderEnabled(provider: provider, metadata: metadata, enabled: true)
        }
    }

    @Test
    func `right click then click pins and unpins a tab without selecting it`() {
        var pins: [ProviderInstanceID?] = []
        var selections: [ProviderSwitcherSelection] = []
        let switcher = self.makeSwitcher(onSelect: { selections.append($0) }, onPinChange: { pins.append($0) })
        #expect(switcher._test_visiblePinIndicatorTags.isEmpty)

        switcher._test_simulateRightClick(buttonTag: 2)
        #expect(switcher._test_pinPromptTitle == L("Pin %@ to Menu Bar", "Claude"))
        #expect(pins.isEmpty)

        _ = switcher._test_simulateRuntimeClick(buttonTag: 1)
        #expect(pins == [.claude])
        #expect(switcher._test_pinPromptTitle == nil)
        #expect(switcher._test_visiblePinIndicatorTags == [2])

        switcher._test_simulateRightClick(buttonTag: 2)
        #expect(switcher._test_pinPromptTitle == L("Unpin %@ from Menu Bar", "Claude"))
        _ = switcher._test_simulateRuntimeClick(buttonTag: 2)
        #expect(pins == [.claude, nil])
        #expect(switcher._test_visiblePinIndicatorTags.isEmpty)
        #expect(selections.isEmpty)
    }

    @Test
    func `second right click cancels and overview offers no pin`() {
        var pins: [ProviderInstanceID?] = []
        let switcher = self.makeSwitcher(pinned: .codex, onPinChange: { pins.append($0) })
        #expect(switcher._test_visiblePinIndicatorTags == [1])

        switcher._test_simulateRightClick(buttonTag: 0)
        #expect(switcher._test_pinPromptTitle == nil)

        switcher._test_simulateRightClick(buttonTag: 3)
        #expect(switcher._test_pinPromptTitle != nil)
        switcher._test_simulateRightClick(buttonTag: 3)
        #expect(switcher._test_pinPromptTitle == nil)
        #expect(pins.isEmpty)
        #expect(switcher._test_simulateRuntimeClick(buttonTag: 2))
    }

    @Test
    func `pin outranks last viewed tab overview and highest usage`() throws {
        let settings = testSettingsStore(suiteName: "ProviderPinningTests-icon")
        settings.statusChecksEnabled = false
        settings.refreshFrequency = .manual
        settings.mergeIcons = true
        try self.enable([.codex, .claude], in: settings)

        let fetcher = UsageFetcher()
        let store = UsageStore(fetcher: fetcher, browserDetection: BrowserDetection(cacheTTL: 0), settings: settings)
        let controller = StatusItemController(
            store: store,
            settings: settings,
            account: fetcher.loadAccountInfo(),
            updater: DisabledUpdaterController(),
            preferencesSelection: PreferencesSelection(),
            statusBar: testStatusBar())
        defer { controller.releaseStatusItemsForTesting() }
        for (provider, used) in [(UsageProvider.codex, 80.0), (.claude, 20.0)] {
            store._setSnapshotForTesting(
                UsageSnapshot(
                    primary: RateWindow(usedPercent: used, windowMinutes: nil, resetsAt: nil, resetDescription: nil),
                    secondary: nil,
                    updatedAt: Date()),
                provider: provider)
        }

        controller.setPinnedMenuBarProvider(.claude)
        #expect(controller.lastAppliedMergedIconRenderSignature?.contains("provider=claude") == true)

        settings.selectedMenuProvider = .codex
        #expect(controller.primaryProviderForUnifiedIcon() == .claude)
        #expect(controller.resolvedMenuProvider() == .codex)

        settings.mergedMenuLastSelectedWasOverview = true
        #expect(controller.primaryProviderForUnifiedIcon() == .claude)
        settings.mergedMenuLastSelectedWasOverview = false

        settings.menuBarShowsHighestUsage = true
        #expect(controller.primaryProviderForUnifiedIcon() == .claude)

        controller.setPinnedMenuBarProvider(nil)
        #expect(controller.primaryProviderForUnifiedIcon() == .codex)
    }

    @Test
    func `pin persists and clears when its provider is disabled`() throws {
        let suite = "ProviderPinningTests-persistence"
        let defaults = try #require(ScratchUserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let configStore = testConfigStore(suiteName: suite)
        let first = SettingsStore(userDefaults: defaults, configStore: configStore)
        try self.enable([.codex, .claude], in: first)
        first.pinnedMenuBarProvider = .claude

        let second = SettingsStore(userDefaults: defaults, configStore: configStore)
        #expect(second.pinnedMenuBarProvider == .claude)

        let codex = try #require(ProviderRegistry.shared.metadata[.codex])
        second.setProviderEnabled(provider: .codex, metadata: codex, enabled: false)
        #expect(second.pinnedMenuBarProvider == .claude)
        let claude = try #require(ProviderRegistry.shared.metadata[.claude])
        second.setProviderEnabled(provider: .claude, metadata: claude, enabled: false)
        #expect(second.pinnedMenuBarProvider == nil)
        #expect(defaults.string(forKey: "pinnedMenuBarProvider") == nil)
    }
}
