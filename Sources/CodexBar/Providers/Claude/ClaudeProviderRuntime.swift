import CodexBarCore
import Foundation

@MainActor
final class ClaudeProviderRuntime: ProviderRuntime {
    let id: UsageProvider = .claude
    private var lastSwapConfiguration: Configuration?
    private(set) var lastNativeProfileIdentity: String?
    private(set) var nativeProfileTransitionPending = false
    /// When the session each login was told is used up ends. The last reading is cleared when the login changes; this
    /// stays, so returning to a login does not announce the same session again.
    var usedUpSessionEnds: [String: Date] = [:]

    func reconcileNativeProfileEnvironment(
        _ environment: [String: String], store: UsageStore, invalidateInFlight: Bool)
    {
        let identity = environment[ClaudeNativeProfileSelection.identityKey]
        guard identity != self.lastNativeProfileIdentity else { return }
        self.lastNativeProfileIdentity = identity
        self.nativeProfileTransitionPending = true
        if invalidateInFlight { store.invalidateProviderRefreshRequests(.claude) }
        store.clearClaudeCredentialDerivedStateForCredentialSwap()
        store.clearClaudeSwapAccountState()
        store.clearClaudeNativeProfileAccountState()
    }

    func nativeProfileUsagePublished() {
        self.nativeProfileTransitionPending = false
    }

    func start(context: ProviderRuntimeContext) {
        self.reconcileSwapConfiguration(context: context)
    }

    func stop(context: ProviderRuntimeContext) {
        self.lastSwapConfiguration = nil
        context.store.clearClaudeSwapAccountState()
        context.store.clearClaudeNativeProfileAccountState()
    }

    func settingsDidChange(context: ProviderRuntimeContext) {
        self.reconcileNativeProfileEnvironment(
            context.store.claudeNativeProfileFetchEnvironment(), store: context.store, invalidateInFlight: true)
        self.reconcileSwapConfiguration(context: context)
        if !context.store.isEnabled(.claude) {
            context.store.clearClaudeNativeProfileAccountState()
        }
    }

    private func reconcileSwapConfiguration(context: ProviderRuntimeContext) {
        let configuration = Configuration(
            providerEnabled: context.store.isEnabled(.claude),
            enabled: context.settings.claudeSwapEnabled,
            executablePath: context.settings.claudeSwapExecutablePath)
        guard configuration != self.lastSwapConfiguration else { return }
        self.lastSwapConfiguration = configuration

        // Cancel before clearing so an old executable can never repopulate the menu.
        context.store.clearClaudeSwapAccountState()
        guard configuration.providerEnabled, configuration.enabled, !configuration.executablePath.isEmpty else {
            return
        }
        context.store.scheduleClaudeSwapAccountRefresh()
    }

    private struct Configuration: Equatable {
        let providerEnabled: Bool
        let enabled: Bool
        let executablePath: String
    }
}
