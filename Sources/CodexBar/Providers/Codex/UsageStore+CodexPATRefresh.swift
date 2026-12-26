import CodexBarCore
import Foundation

extension UsageStore {
    struct CodexRefreshOutcomeResolution {
        let provider: UsageProvider
        let initialOutcome: ProviderFetchOutcome
        let expectedGuard: CodexAccountScopedRefreshGuard?
        let previousSnapshot: UsageSnapshot?
        let previousSourceLabel: String?
        let missingWindowBackfillSnapshot: UsageSnapshot?
        let pendingWeeklyResetCandidate: CodexWeeklyResetPublicationCandidate?
        let fetchOutcome: @Sendable () async -> ProviderFetchOutcome
        let generation: UInt64
    }

    nonisolated static func isCodexPATOutcome(_ outcome: ProviderFetchOutcome) -> Bool {
        guard case let .success(result) = outcome.result else { return false }
        return self.isCodexPATResult(result)
    }

    nonisolated static func isCodexPATResult(_ result: ProviderFetchResult) -> Bool {
        result.strategyID == "codex.pat" || result.sourceLabel == "pat"
    }

    nonisolated static func codexPublicationRefreshOverrides(
        provider: UsageProvider,
        outcome: ProviderFetchOutcome,
        explicitPAT: Bool,
        expectedGuard: CodexAccountScopedRefreshGuard?,
        limitResetOwnerKey: CodexLimitResetOwnerKey?) -> (
        CodexAccountScopedRefreshGuard?,
        CodexLimitResetOwnerKey?)
    {
        let publishesPAT = provider == .codex && self.isCodexPATOutcome(outcome)
        let explicitPATFailure = explicitPAT && {
            if case .failure = outcome.result { return true }
            return false
        }()
        if publishesPAT || explicitPATFailure {
            return (nil, publishesPAT ? nil : limitResetOwnerKey)
        }
        return (expectedGuard, limitResetOwnerKey)
    }

    func resolvedCodexRefreshOutcome(
        _ resolution: CodexRefreshOutcomeResolution) async -> (ProviderFetchOutcome, requiresCurrentCredential: Bool)?
    {
        guard resolution.provider == .codex else { return (resolution.initialOutcome, false) }
        guard !Task.isCancelled,
              self.isCurrentProviderRefreshGeneration(.codex, generation: resolution.generation)
        else { return nil }
        if case let .success(result) = resolution.initialOutcome.result,
           !Self.isCodexPATOutcome(resolution.initialOutcome),
           let expectedGuard = resolution.expectedGuard,
           !self.shouldApplyCodexUsageResult(
               expectedGuard: expectedGuard,
               usage: result.usage.scoped(to: .codex))
        {
            self.retireCodexStateIfRefreshOwnerChanged(
                expectedGuard: expectedGuard,
                generation: resolution.generation)
            return nil
        }
        let pendingCandidate = resolution.pendingWeeklyResetCandidate.flatMap { candidate in
            resolution.expectedGuard == self.freshCodexAccountScopedRefreshGuard() ? candidate : nil
        }
        let admission = await Self.codexOutcomeAdmittedForPublication(
            initialOutcome: resolution.initialOutcome,
            previousSnapshot: resolution.previousSnapshot,
            previousSourceLabel: resolution.previousSourceLabel,
            missingWindowBackfillSnapshot: resolution.missingWindowBackfillSnapshot,
            pendingCandidate: pendingCandidate,
            credentialBinding: resolution.expectedGuard?.weeklyResetCredentialBinding,
            fetchConfirmation: resolution.fetchOutcome)
        guard !Task.isCancelled,
              self.isCurrentProviderRefreshGeneration(.codex, generation: resolution.generation)
        else { return nil }
        if admission.requiresCurrentCredential, let expectedGuard = resolution.expectedGuard,
           expectedGuard.weeklyResetCredentialBinding != self.freshCodexAccountScopedRefreshGuard()
               .weeklyResetCredentialBinding
        {
            self.reconcileCodexWeeklyResetRowsAfterCredentialChange()
            self.retireCodexStateIfRefreshOwnerChanged(expectedGuard: expectedGuard, generation: resolution.generation)
            return nil
        }
        self.persistCodexWeeklyResetPublicationCandidate(
            admission.pendingCandidate,
            expectedGuard: resolution.expectedGuard,
            previousSnapshot: resolution.previousSnapshot)
        guard let admittedOutcome = admission.outcome else {
            if let expectedGuard = resolution.expectedGuard {
                self.retireCodexStateIfRefreshOwnerChanged(
                    expectedGuard: expectedGuard,
                    generation: resolution.generation)
            }
            if let success = admission.withheldSuccess, let expectedGuard = resolution.expectedGuard {
                self.clearCodexFetchErrorAfterWithheldPublication(
                    success: success,
                    expectedGuard: expectedGuard,
                    generation: resolution.generation)
            }
            return nil
        }
        if case let .success(result) = admittedOutcome.result,
           !Self.isCodexPATOutcome(admittedOutcome),
           let expectedGuard = resolution.expectedGuard,
           !self.shouldApplyCodexUsageResult(
               expectedGuard: expectedGuard,
               usage: result.usage.scoped(to: .codex))
        {
            self.retireCodexStateIfRefreshOwnerChanged(
                expectedGuard: expectedGuard,
                generation: resolution.generation)
            return nil
        }
        return (admittedOutcome, admission.requiresCurrentCredential)
    }
}
