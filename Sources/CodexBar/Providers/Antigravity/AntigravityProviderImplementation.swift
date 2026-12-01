import AppKit
import CodexBarCore
import Foundation

struct AntigravityProviderImplementation: ProviderImplementation {
    let id: UsageProvider = .antigravity

    @MainActor
    func presentation(context _: ProviderPresentationContext) -> ProviderPresentation {
        ProviderPresentation { _ in "Google Antigravity CLI" }
    }

    func makeRuntime() -> (any ProviderRuntime)? {
        AntigravityProviderRuntime()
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

@MainActor
private final class AntigravityProviderRuntime: ProviderRuntime {
    let id: UsageProvider = .antigravity

    func providerDidFail(context: ProviderRuntimeContext, provider: UsageProvider, error: Error) {
        guard context.store.lastKnownResetSnapshots[provider.instanceID] != nil else { return }
        context.store.clearProviderRuntimeState(provider)
        context.store.errors[provider.instanceID] = error.localizedDescription
    }
}
