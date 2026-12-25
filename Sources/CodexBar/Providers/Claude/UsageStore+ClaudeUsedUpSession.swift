import CodexBarCore
import Foundation

extension UsageStore {
    /// Whether this Claude login already heard that the session it is in is used up.
    func wasToldClaudeSessionIsUsedUp(provider: UsageProvider, login: String?, at date: Date) -> Bool {
        guard provider == .claude,
              let owner = self.claudeSessionOwner(login: login),
              let end = (self.providerRuntimes[.claude] as? ClaudeProviderRuntime)?.usedUpSessionEnds[owner]
        else { return false }
        return date < end
    }

    func rememberClaudeSessionAnnouncement(
        _ outcome: SessionQuotaTransitionOutcome,
        window: RateWindow,
        provider: UsageProvider,
        login: String?)
    {
        guard provider == .claude,
              let owner = self.claudeSessionOwner(login: login),
              let runtime = self.providerRuntimes[.claude] as? ClaudeProviderRuntime
        else { return }
        if outcome == .depleted {
            runtime.usedUpSessionEnds[owner] = window.resetsAt
        } else if !SessionQuotaNotificationLogic.isDepleted(window.remainingPercent) {
            runtime.usedUpSessionEnds[owner] = nil
        }
    }

    /// `nil` when the login is unknown, because its session could belong to anyone.
    private func claudeSessionOwner(login: String?) -> String? {
        self.settings.effectiveSelectedTokenAccount(for: .claude)?.id.uuidString ?? login
    }
}
