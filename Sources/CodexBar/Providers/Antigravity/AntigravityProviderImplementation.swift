import AppKit
import CodexBarCore
import Foundation
import SwiftUI

struct AntigravityProviderImplementation: ProviderImplementation {
    let id: UsageProvider = .antigravity

    @MainActor
    func presentation(context _: ProviderPresentationContext) -> ProviderPresentation {
        ProviderPresentation { $0.settings.selectedAntigravityJonesCodeProfile?.displayName ?? "Google Antigravity CLI"
        }
    }

    func makeRuntime() -> (any ProviderRuntime)? {
        AntigravityProviderRuntime()
    }

    @MainActor
    func settingsPickers(context: ProviderSettingsContext) -> [ProviderSettingsPickerDescriptor] {
        let settings = context.settings
        let profiles = settings.antigravityJonesCodeProfiles
        guard profiles.count > 1 else { return [] }
        return [ProviderSettingsPickerDescriptor(
            id: "antigravity-jones-code-profile",
            title: "Jones Code profile",
            subtitle: "Choose which Antigravity account to show.",
            binding: Binding(
                get: { settings.selectedAntigravityJonesCodeProfile?.instanceId ?? "" },
                set: { settings.selectAntigravityJonesCodeProfile($0) }),
            options: profiles.map { profile in
                let duplicateName = profiles.count { $0.displayName == profile.displayName } > 1
                return .init(
                    id: profile.instanceId,
                    title: duplicateName ? "\(profile.displayName) (\(profile.instanceId))" : profile.displayName)
            },
            isVisible: nil,
            onChange: nil)]
    }

    @MainActor
    func settingsActions(context _: ProviderSettingsContext) -> [ProviderSettingsActionsDescriptor] {
        [
            ProviderSettingsActionsDescriptor(
                id: "antigravity-setup",
                title: "Google account setup",
                subtitle: "Sign in with your Google AI account in the official Antigravity CLI.",
                actions: [
                    ProviderSettingsActionDescriptor(
                        id: "antigravity-guide",
                        title: "Setup instructions",
                        style: .link,
                        isVisible: nil,
                        perform: {
                            let guide = "https://github.com/Jones-Systems/CodexBar/blob/main/docs/antigravity.md"
                            if let url = URL(string: guide) {
                                NSWorkspace.shared.open(url)
                            }
                        }),
                ],
                isVisible: nil),
        ]
    }
}

extension SettingsStore {
    var selectedAntigravityJonesCodeProfile: JonesCodeProviderDiscovery.AntigravityProfile? {
        let id = self.providerConfig(for: .antigravity)?.antigravityJonesCodeInstanceID
        return self.antigravityJonesCodeProfiles.first { $0.instanceId == id } ?? self.antigravityJonesCodeProfiles
            .first
    }

    func selectAntigravityJonesCodeProfile(_ id: String) {
        guard self.antigravityJonesCodeProfiles.contains(where: { $0.instanceId == id }),
              self.selectedAntigravityJonesCodeProfile?.instanceId != id else { return }
        self.updateProviderConfig(provider: .antigravity) { $0.antigravityJonesCodeInstanceID = id }
    }

    func refreshAntigravityJonesCodeProfiles() {
        let profiles = JonesCodeProviderDiscovery.discover().antigravity
        guard profiles != self.antigravityJonesCodeProfiles else { return }
        self.antigravityJonesCodeProfiles = profiles
        self.updateProviderState(config: self.configSnapshot)
    }
}

@MainActor
final class AntigravityProviderRuntime: ProviderRuntime {
    let id: UsageProvider = .antigravity

    private var selectedProfile: JonesCodeProviderDiscovery.AntigravityProfile?

    func settingsDidChange(context: ProviderRuntimeContext) {
        self.reconcileProfile(settings: context.settings, store: context.store)
    }

    func reconcileProfile(settings: SettingsStore, store: UsageStore) {
        let profile = settings.selectedAntigravityJonesCodeProfile
        guard profile != self.selectedProfile else { return }
        self.selectedProfile = profile
        store.clearProviderState(.antigravity)
    }

    func providerDidFail(context: ProviderRuntimeContext, provider: UsageProvider, error: Error) {
        guard context.store.lastKnownResetSnapshots[provider.instanceID] != nil else { return }
        context.store.clearProviderRuntimeState(provider)
        context.store.errors[provider.instanceID] = error.localizedDescription
    }
}
