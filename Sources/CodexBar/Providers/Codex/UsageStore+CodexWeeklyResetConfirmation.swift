import CodexBarCore
import Foundation

extension UsageStore {
    typealias CodexWeeklyConfirmationFetch = @Sendable () async -> ProviderFetchOutcome

    struct CodexWeeklyResetPublicationAdmission {
        var outcome: ProviderFetchOutcome?
        let pendingCandidate: CodexWeeklyResetPublicationCandidate?
        /// Nil publication alone cannot distinguish a withheld success from a failed confirmation.
        var withheldSuccess: ProviderFetchResult?
        var usesConfirmation = false

        var requiresCurrentCredential: Bool {
            self.usesConfirmation || self.pendingCandidate != nil
        }
    }

    struct CodexWeeklyResetPublicationTrace {
        let previousSnapshot: UsageSnapshot?
        let missingWindowBackfillSnapshot: UsageSnapshot?
        let publicationBaseline: UsageSnapshot?
        let initialSnapshot: UsageSnapshot
        let confirmationSnapshot: UsageSnapshot?
    }

    private struct CodexMissingWeeklyAdmissionInput {
        let rawInitialSnapshot: UsageSnapshot
        let previousSnapshot: UsageSnapshot?
        let publicationBaseline: UsageSnapshot?
        let missingWindowBackfillSnapshot: UsageSnapshot?
        let publicationInitialOutcome: ProviderFetchOutcome
        let pendingCandidate: CodexWeeklyResetPublicationCandidate?
    }

    nonisolated static func codexOutcomeAdmittedForPublication(
        initialOutcome: ProviderFetchOutcome,
        previousSnapshot: UsageSnapshot?,
        previousSourceLabel: String?,
        missingWindowBackfillSnapshot: UsageSnapshot?,
        pendingCandidate: CodexWeeklyResetPublicationCandidate? = nil,
        credentialBinding: CodexWeeklyResetCredentialBinding? = nil,
        observedAt: Date = CodexWeeklyResetConfirmation.observationDate,
        fetchConfirmation: @escaping CodexWeeklyConfirmationFetch) async -> CodexWeeklyResetPublicationAdmission
    {
        var candidateForRetry: CodexWeeklyResetPublicationCandidate? = pendingCandidate.flatMap {
            guard $0.credentialBinding == credentialBinding else { return nil }
            if let reason = CodexWeeklyResetConfirmation.delayedCandidateRejection($0, observedAt: observedAt) {
                Self.logCodexWeeklyResetCandidateDecision(
                    stage: "candidateRetention", decision: "discardCandidate", reason: reason)
                return nil
            }
            return $0
        }
        guard case let .success(rawInitialResult) = initialOutcome.result else {
            return CodexWeeklyResetPublicationAdmission(outcome: initialOutcome, pendingCandidate: candidateForRetry)
        }
        let externalOAuthSource = rawInitialResult.codexExternalOAuthSource
        if externalOAuthSource != nil { candidateForRetry = nil }
        let rawInitialSnapshot = rawInitialResult.usage.scoped(to: .codex)
        let cachedBaseline = [previousSnapshot, missingWindowBackfillSnapshot]
            .compactMap(\.self)
            .max { $0.updatedAt < $1.updatedAt }
        // A fresh exact OAuth reading with a changed, known plan for the same account starts a new quota
        // baseline: the previous plan's windows are not evidence of a reset (or a regression) on the new one.
        let planChanged = Self.codexVerifiedPlanChange(
            initialResult: rawInitialResult,
            initialSnapshot: rawInitialSnapshot,
            planBaseline: previousSnapshot ?? missingWindowBackfillSnapshot,
            cachedBaseline: cachedBaseline)
        let previousSnapshot = planChanged ? nil : previousSnapshot
        let missingWindowBackfillSnapshot = planChanged ? nil : missingWindowBackfillSnapshot
        let publicationBaseline = planChanged ? nil : cachedBaseline
        if planChanged { candidateForRetry = nil }
        let publicationInitialOutcome = initialOutcome.backfillingCodexResetWindows(from: missingWindowBackfillSnapshot)

        if CodexConsumerProjection.sourceRateWindow(for: .weekly, snapshot: rawInitialSnapshot) == nil {
            return Self.codexMissingWeeklyAdmission(input: CodexMissingWeeklyAdmissionInput(
                rawInitialSnapshot: rawInitialSnapshot,
                previousSnapshot: previousSnapshot,
                publicationBaseline: publicationBaseline,
                missingWindowBackfillSnapshot: missingWindowBackfillSnapshot,
                publicationInitialOutcome: publicationInitialOutcome,
                pendingCandidate: candidateForRetry))
        }

        let initialDecision = CodexWeeklyResetConfirmation.initialDecision(
            previous: publicationBaseline,
            initial: rawInitialSnapshot)
        Self.logCodexWeeklyResetInitialDecision(
            initialDecision,
            previousSnapshot: previousSnapshot,
            missingWindowBackfillSnapshot: missingWindowBackfillSnapshot,
            publicationBaseline: publicationBaseline,
            initialSnapshot: rawInitialSnapshot)
        switch initialDecision {
        case .publishInitial:
            return CodexWeeklyResetPublicationAdmission(
                outcome: publicationInitialOutcome,
                pendingCandidate: nil)
        case .preservePrevious:
            return CodexWeeklyResetPublicationAdmission(
                outcome: nil,
                pendingCandidate: Self.codexCandidateAfterPreservedInitial(
                    candidateForRetry,
                    previousSnapshot: previousSnapshot,
                    initialSnapshot: rawInitialSnapshot,
                    initialResult: rawInitialResult,
                    observedAt: observedAt),
                withheldSuccess: rawInitialResult)
        case .requiresConfirmation:
            break
        }

        // The selected home can change during either read and return to its original state before publication.
        // PAT can come from an ambient home, so bind its second read to the actual first PAT read.
        // An external OAuth read can establish its own binding only when the selected home has no native fingerprint.
        let usesPAT = Self.isCodexPATResult(rawInitialResult)
        let expectedFingerprint = usesPAT || externalOAuthSource != nil
            ? rawInitialResult.codexAuthFingerprint
            : credentialBinding?.authFingerprint
        guard externalOAuthSource == nil || (credentialBinding?.authFingerprint == nil && expectedFingerprint != nil),
              Self.codexWeeklyReadMatchesCredential(rawInitialResult, expectedFingerprint, binding: credentialBinding)
        else {
            return CodexWeeklyResetPublicationAdmission(outcome: nil, pendingCandidate: nil, usesConfirmation: true)
        }
        if let pendingCandidate = candidateForRetry {
            let evaluation = CodexWeeklyResetConfirmation.evaluateDelayedCandidate(
                previous: previousSnapshot,
                candidate: pendingCandidate,
                current: rawInitialSnapshot,
                currentIsExactOAuth: Self.isExactCodexOAuthResult(rawInitialResult),
                observedAt: observedAt)
            Self.logCodexWeeklyResetPublicationDecision(
                stage: "delayedConfirmation",
                decision: String(describing: evaluation.decision),
                reason: evaluation.reason,
                trace: CodexWeeklyResetPublicationTrace(
                    previousSnapshot: previousSnapshot,
                    missingWindowBackfillSnapshot: missingWindowBackfillSnapshot,
                    publicationBaseline: publicationBaseline,
                    initialSnapshot: rawInitialSnapshot,
                    confirmationSnapshot: pendingCandidate.snapshot))
            switch evaluation.decision {
            case .publishCurrent:
                return CodexWeeklyResetPublicationAdmission(
                    outcome: publicationInitialOutcome,
                    pendingCandidate: nil,
                    usesConfirmation: true)
            case .retainCandidate:
                return CodexWeeklyResetPublicationAdmission(
                    outcome: nil,
                    pendingCandidate: pendingCandidate,
                    withheldSuccess: rawInitialResult)
            case .discardCandidate:
                candidateForRetry = nil
            }
        }

        guard !Task.isCancelled else {
            return CodexWeeklyResetPublicationAdmission(outcome: nil, pendingCandidate: candidateForRetry)
        }
        let confirmationOutcome = await fetchConfirmation()
        guard !Task.isCancelled,
              case let .success(confirmationResult) = confirmationOutcome.result
        else {
            return CodexWeeklyResetPublicationAdmission(
                outcome: nil, pendingCandidate: candidateForRetry, usesConfirmation: true)
        }
        guard Self.isCodexPATResult(confirmationResult) == usesPAT,
              confirmationResult.codexExternalOAuthSource == externalOAuthSource,
              Self.codexWeeklyReadMatchesCredential(confirmationResult, expectedFingerprint, binding: credentialBinding)
        else {
            return CodexWeeklyResetPublicationAdmission(outcome: nil, pendingCandidate: nil, usesConfirmation: true)
        }
        let trace = CodexWeeklyResetPublicationTrace(
            previousSnapshot: previousSnapshot,
            missingWindowBackfillSnapshot: missingWindowBackfillSnapshot,
            publicationBaseline: publicationBaseline,
            initialSnapshot: rawInitialSnapshot,
            confirmationSnapshot: confirmationResult.usage.scoped(to: .codex))
        return Self.codexConfirmedAdmission(
            outcome: confirmationOutcome,
            results: (initial: rawInitialResult, confirmation: confirmationResult),
            previousSourceLabel: previousSourceLabel,
            trace: trace,
            evidence: (binding: credentialBinding, observedAt: observedAt))
    }

    private nonisolated static func codexConfirmedAdmission(
        outcome: ProviderFetchOutcome,
        results: (initial: ProviderFetchResult, confirmation: ProviderFetchResult),
        previousSourceLabel: String?,
        trace: CodexWeeklyResetPublicationTrace,
        evidence: (binding: CodexWeeklyResetCredentialBinding?, observedAt: Date))
        -> CodexWeeklyResetPublicationAdmission
    {
        let confirmationSnapshot = results.confirmation.usage.scoped(to: .codex)
        guard CodexIdentityResolver.normalizeEmail(trace.initialSnapshot.accountEmail(for: .codex)) ==
            CodexIdentityResolver.normalizeEmail(confirmationSnapshot.accountEmail(for: .codex))
        else {
            Self.logCodexWeeklyResetPublicationDecision(
                stage: "confirmation",
                decision: "preservePreviousAccountMismatch",
                trace: trace)
            return CodexWeeklyResetPublicationAdmission(
                outcome: nil,
                pendingCandidate: nil,
                usesConfirmation: true)
        }
        let confirmationDecision = CodexWeeklyResetConfirmation.confirmationDecision(
            previous: trace.publicationBaseline,
            previousEvidence: trace.previousSnapshot,
            initial: trace.initialSnapshot,
            confirmation: confirmationSnapshot)
        Self.logCodexWeeklyResetPublicationDecision(
            stage: "confirmation",
            decision: String(describing: confirmationDecision),
            trace: trace)
        switch confirmationDecision {
        case .publishConfirmation:
            return CodexWeeklyResetPublicationAdmission(
                outcome: outcome.backfillingCodexResetWindows(from: trace.missingWindowBackfillSnapshot),
                pendingCandidate: nil,
                usesConfirmation: true)
        case .preservePrevious:
            let candidate = Self.makeCodexDelayedCandidate(
                previousSourceLabel: previousSourceLabel,
                results: results,
                trace: trace,
                credentialBinding: evidence.binding,
                observedAt: evidence.observedAt)
            return CodexWeeklyResetPublicationAdmission(
                outcome: nil,
                pendingCandidate: candidate,
                withheldSuccess: results.confirmation,
                usesConfirmation: true)
        }
    }

    private nonisolated static func codexWeeklyReadMatchesCredential(
        _ result: ProviderFetchResult,
        _ expectedFingerprint: String?,
        binding: CodexWeeklyResetCredentialBinding?) -> Bool
    {
        guard binding != nil || expectedFingerprint != nil else { return true }
        // CLI RPC supplies account usage without the OAuth/PAT fingerprint. Its observation still
        // goes through the two-read account and reset checks and the caller's current-account guard.
        if result.strategyKind == .cli, result.strategyID == "codex.cli", result.codexAuthFingerprint == nil {
            return true
        }
        guard let expectedFingerprint else { return false }
        return expectedFingerprint == result.codexAuthFingerprint
    }

    private nonisolated static func makeCodexDelayedCandidate(
        previousSourceLabel: String?,
        results: (initial: ProviderFetchResult, confirmation: ProviderFetchResult),
        trace: CodexWeeklyResetPublicationTrace,
        credentialBinding: CodexWeeklyResetCredentialBinding?,
        observedAt: Date) -> CodexWeeklyResetPublicationCandidate?
    {
        // Persisted candidates bind to a native home fingerprint. External OAuth can confirm within one refresh.
        guard results.initial.codexExternalOAuthSource == nil else { return nil }
        let evaluation = CodexWeeklyResetConfirmation.evaluateDelayedCandidateCreation(
            previous: trace.previousSnapshot,
            initial: trace.initialSnapshot,
            confirmation: results.confirmation.usage.scoped(to: .codex),
            sourceEvidence: .init(
                previousIsExactOAuth: previousSourceLabel?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() == "oauth",
                initialIsExactOAuth: Self.isExactCodexOAuthResult(results.initial),
                confirmationIsExactOAuth: Self.isExactCodexOAuthResult(results.confirmation)),
            credentialBinding: credentialBinding,
            observedAt: observedAt)
        Self.logCodexWeeklyResetPublicationDecision(
            stage: "candidateCreation",
            decision: evaluation.candidate == nil ? "rejected" : "created",
            reason: evaluation.reason,
            trace: trace)
        return evaluation.candidate
    }

    private nonisolated static func codexMissingWeeklyAdmission(
        input: CodexMissingWeeklyAdmissionInput) -> CodexWeeklyResetPublicationAdmission
    {
        let rawInitialSnapshot = input.rawInitialSnapshot
        let withheldSuccess: ProviderFetchResult? = if case let .success(result) = input.publicationInitialOutcome
            .result
        {
            result
        } else {
            nil
        }
        guard rawInitialSnapshot.updatedAt.timeIntervalSinceReferenceDate.isFinite,
              input.previousSnapshot.map({
                  $0.updatedAt.timeIntervalSinceReferenceDate.isFinite &&
                      rawInitialSnapshot.updatedAt > $0.updatedAt
              }) ?? true,
              input.missingWindowBackfillSnapshot.map({
                  $0.updatedAt.timeIntervalSinceReferenceDate.isFinite &&
                      rawInitialSnapshot.updatedAt >= $0.updatedAt
              }) ?? true
        else {
            return CodexWeeklyResetPublicationAdmission(
                outcome: nil,
                pendingCandidate: input.pendingCandidate,
                withheldSuccess: withheldSuccess)
        }
        if CodexConsumerProjection.sourceRateWindow(for: .weekly, snapshot: input.publicationBaseline) != nil,
           case let .success(publicationResult) = input.publicationInitialOutcome.result,
           CodexConsumerProjection.sourceRateWindow(
               for: .weekly,
               snapshot: publicationResult.usage.scoped(to: .codex)) == nil
        {
            return CodexWeeklyResetPublicationAdmission(
                outcome: nil,
                pendingCandidate: input.pendingCandidate,
                withheldSuccess: withheldSuccess)
        }
        return CodexWeeklyResetPublicationAdmission(
            outcome: input.publicationInitialOutcome,
            pendingCandidate: nil)
    }

    private nonisolated static func codexCandidateAfterPreservedInitial(
        _ candidate: CodexWeeklyResetPublicationCandidate?,
        previousSnapshot: UsageSnapshot?,
        initialSnapshot: UsageSnapshot,
        initialResult: ProviderFetchResult,
        observedAt: Date) -> CodexWeeklyResetPublicationCandidate?
    {
        guard let candidate else { return nil }
        let evaluation = CodexWeeklyResetConfirmation.evaluateDelayedCandidate(
            previous: previousSnapshot,
            candidate: candidate,
            current: initialSnapshot,
            currentIsExactOAuth: Self.isExactCodexOAuthResult(initialResult),
            observedAt: observedAt)
        Self.logCodexWeeklyResetCandidateDecision(
            stage: "preservedInitialCandidate",
            decision: String(describing: evaluation.decision),
            reason: evaluation.reason)
        return evaluation.decision == .discardCandidate ? nil : candidate
    }

    private nonisolated static func logCodexWeeklyResetInitialDecision(
        _ decision: CodexWeeklyResetConfirmation.InitialDecision,
        previousSnapshot: UsageSnapshot?,
        missingWindowBackfillSnapshot: UsageSnapshot?,
        publicationBaseline: UsageSnapshot?,
        initialSnapshot: UsageSnapshot)
    {
        guard decision != .publishInitial else { return }
        self.logCodexWeeklyResetPublicationDecision(
            stage: "initial",
            decision: String(describing: decision),
            trace: CodexWeeklyResetPublicationTrace(
                previousSnapshot: previousSnapshot,
                missingWindowBackfillSnapshot: missingWindowBackfillSnapshot,
                publicationBaseline: publicationBaseline,
                initialSnapshot: initialSnapshot,
                confirmationSnapshot: nil))
    }

    /// Exposed for weekly-reset admission: only a fresh, exact OAuth reading newer than every cached
    /// baseline can establish a verified plan change for the same account.
    nonisolated static func codexVerifiedPlanChange(
        initialResult: ProviderFetchResult,
        initialSnapshot: UsageSnapshot,
        planBaseline: UsageSnapshot?,
        cachedBaseline: UsageSnapshot?) -> Bool
    {
        guard let cachedBaseline,
              self.isExactCodexOAuthResult(initialResult),
              initialSnapshot.updatedAt > cachedBaseline.updatedAt
        else { return false }
        return self.codexPlanChanged(from: planBaseline, to: initialSnapshot)
    }

    private nonisolated static func isExactCodexOAuthResult(_ result: ProviderFetchResult) -> Bool {
        guard case .oauth = result.strategyKind else { return false }
        return result.sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "oauth"
            && result.usage.scoped(to: .codex).dataConfidence == .exact
    }

    private nonisolated static func logCodexWeeklyResetPublicationDecision(
        stage: String,
        decision: String,
        reason: CodexWeeklyResetConfirmation.Reason? = nil,
        trace: CodexWeeklyResetPublicationTrace)
    {
        CodexBarLog.logger(LogCategories.provider(.codex, scope: "weekly-reset-publication")).debug(
            "Codex weekly reset publication decision",
            metadata: self.codexWeeklyResetPublicationMetadata(
                stage: stage, decision: decision, reason: reason, trace: trace))
    }

    private nonisolated static func logCodexWeeklyResetCandidateDecision(
        stage: String,
        decision: String,
        reason: CodexWeeklyResetConfirmation.Reason)
    {
        CodexBarLog.logger(LogCategories.provider(.codex, scope: "weekly-reset-publication")).debug(
            "Codex weekly reset candidate decision",
            metadata: ["stage": stage, "decision": decision, "reason": reason.rawValue])
    }

    nonisolated static func codexWeeklyResetPublicationMetadata(
        stage: String,
        decision: String,
        reason: CodexWeeklyResetConfirmation.Reason? = nil,
        trace: CodexWeeklyResetPublicationTrace) -> [String: String]
    {
        var metadata: [String: String] = [
            "stage": stage,
            "decision": decision,
        ]
        if let reason {
            metadata["reason"] = reason.rawValue
        }
        Self.appendCodexWeeklyResetTrace(
            snapshot: trace.previousSnapshot,
            prefix: "previousSnapshot",
            metadata: &metadata)
        Self.appendCodexWeeklyResetTrace(
            snapshot: trace.missingWindowBackfillSnapshot,
            prefix: "missingWindowBackfillSnapshot",
            metadata: &metadata)
        Self.appendCodexWeeklyResetTrace(
            snapshot: trace.publicationBaseline,
            prefix: "publicationBaseline",
            metadata: &metadata)
        Self.appendCodexWeeklyResetTrace(
            snapshot: trace.initialSnapshot,
            prefix: "initial",
            metadata: &metadata)
        Self.appendCodexWeeklyResetTrace(
            snapshot: trace.confirmationSnapshot,
            prefix: "confirmation",
            metadata: &metadata)
        metadata["initialConfirmationAccountMatches"] = Self.codexWeeklyResetCompatibility(
            snapshots: [trace.initialSnapshot, trace.confirmationSnapshot],
            value: { CodexIdentityResolver.normalizeEmail($0.accountEmail(for: .codex)) })
        metadata["stableAccountCompatible"] = Self.codexWeeklyResetCompatibility(
            snapshots: [trace.previousSnapshot, trace.initialSnapshot, trace.confirmationSnapshot],
            value: { CodexIdentityResolver.normalizeEmail($0.accountEmail(for: .codex)) })
        metadata["stablePlanCompatible"] = Self.codexWeeklyResetCompatibility(
            snapshots: [trace.previousSnapshot, trace.initialSnapshot, trace.confirmationSnapshot],
            value: { snapshot in
                snapshot.loginMethod(for: .codex)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
            })
        return metadata
    }

    private nonisolated static func codexWeeklyResetCompatibility(
        snapshots: [UsageSnapshot?],
        value: (UsageSnapshot) -> String?) -> String
    {
        let values = snapshots.map { $0.flatMap(value) }
        guard let first = values.compactMap(\.self).first,
              values.allSatisfy({ $0 != nil })
        else {
            return "unknown"
        }
        return String(values.allSatisfy { $0 == first })
    }

    private nonisolated static func appendCodexWeeklyResetTrace(
        snapshot: UsageSnapshot?,
        prefix: String,
        metadata: inout [String: String])
    {
        guard let snapshot else {
            metadata["\(prefix).present"] = "false"
            return
        }
        let weekly = CodexConsumerProjection.sourceRateWindow(for: .weekly, snapshot: snapshot)
        metadata["\(prefix).present"] = "true"
        metadata["\(prefix).updatedAt"] = String(format: "%.0f", snapshot.updatedAt.timeIntervalSince1970)
        metadata["\(prefix).weeklyUsedPercent"] = weekly.map { String(format: "%.3f", $0.usedPercent) } ?? "nil"
        metadata["\(prefix).resetBoundary"] = weekly?.resetsAt.map {
            String(format: "%.0f", $0.timeIntervalSince1970)
        } ?? "nil"
        metadata["\(prefix).accountKnown"] = String(
            CodexIdentityResolver.normalizeEmail(snapshot.accountEmail(for: .codex)) != nil)
        metadata["\(prefix).planKnown"] = String(snapshot.loginMethod(for: .codex) != nil)
        metadata["\(prefix).creditsPresent"] = String(snapshot.codexResetCredits != nil)
        metadata["\(prefix).creditsAvailableCount"] = snapshot.codexResetCredits.map {
            String($0.availableCount)
        } ?? "nil"
    }
}

extension ProviderFetchResult {
    fileprivate var codexExternalOAuthSource: CodexOAuthCredentialSource? {
        guard let source = self.codexOAuthCredentialSource, source != .codexHome else { return nil }
        return source
    }
}
