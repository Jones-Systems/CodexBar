import CodexBarCore
import SwiftUI

extension ClaudeProviderImplementation {
    @MainActor
    func nativeProfilePicker(context: ProviderSettingsContext) -> ProviderSettingsPickerDescriptor {
        let discovery = ClaudeFleetProfileDiscovery.discover()
        var options = [ProviderSettingsPickerOption(id: "", title: "Automatic")]
        options += discovery.profiles.map {
            ProviderSettingsPickerOption(id: $0.alias, title: $0.displayName ?? $0.alias + " (enrolled)")
        }
        if let selected = context.settings.claudeNativeProfileAlias,
           discovery.profile(for: selected) == nil
        {
            options.append(ProviderSettingsPickerOption(id: selected, title: "Unavailable saved profile"))
        }
        return ProviderSettingsPickerDescriptor(
            id: "claude-native-profile",
            title: "Native profile",
            subtitle: "Reuse a Claude profile from Jones Code or Authfleet. " +
                "Explicit credentials, Web, and Admin API keep precedence.",
            dynamicSubtitle: {
                let environment = context.store.claudeNativeProfileFetchEnvironment()
                if ClaudeNativeProfileSelection.isSelected(environment: environment) {
                    if ClaudeNativeProfileSelection.isUnavailable(environment: environment) {
                        return ClaudeNativeProfileSelectionError.unavailable.localizedDescription
                    }
                    return "Selected native profile. Existing credentials and usage access are checked " +
                        "during refresh. " +
                        "Browser usage and extras are excluded from this profile."
                }
                if context.settings.claudeNativeProfileAlias != nil {
                    return "The current credential or source takes precedence over the saved profile."
                }
                switch discovery {
                case .missing:
                    return "No local Authfleet enrollment binding found. Existing source settings remain active."
                case .unavailable: return "Local Authfleet enrollment metadata is unavailable."
                case .available: return nil
                }
            },
            binding: Binding(
                get: {
                    guard let alias = context.settings.claudeNativeProfileAlias else { return "" }
                    return discovery.profile(for: alias)?.alias ?? alias
                },
                set: { context.settings.claudeNativeProfileAlias = $0.isEmpty ? nil : $0 }),
            options: options,
            isVisible: nil,
            onChange: nil)
    }
}
