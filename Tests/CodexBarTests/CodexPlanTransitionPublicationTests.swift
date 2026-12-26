import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

/// Upstream 9013fd81b / 43f757068: a verified Codex subscription change starts a new quota baseline.
/// Jones additions keep the invalidation scoped to the same account and keep HTTP 403 out of the
/// sign-in presentation.
struct CodexPlanTransitionPublicationTests {
    private let epoch = Int(Date().timeIntervalSince1970) - 30

    @Test
    func `new plan cannot borrow missing weekly usage from the old plan`() async throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let current = try self.snapshot(plan: "pro", usedPercent: 5, offset: 10, resetOffset: 3600)
            .with(primary: nil, secondary: nil)
        #expect(UsageStore.codexBackfillingResetWindows(current, from: previous).secondary == nil)
        let admission = await UsageStore.codexOutcomeAdmittedForPublication(
            initialOutcome: self.outcome(current),
            previousSnapshot: previous,
            previousSourceLabel: "oauth",
            missingWindowBackfillSnapshot: previous,
            fetchConfirmation: { self.outcome(current) })
        let published = try #require(admission.outcome).result.get().usage
        #expect(published.secondary == nil)
    }

    @Test(arguments: [0, 5], [false, true])
    func `new token plan replaces previous plan quota baseline`(
        usedPercent: Int, missingPrevious: Bool) async throws
    {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let current = try self.snapshot(plan: "pro", usedPercent: usedPercent, offset: 10, resetOffset: 3600)
        let confirmation = try self.snapshot(plan: "pro", usedPercent: usedPercent, offset: 20, resetOffset: 3600)
        let admission = await UsageStore.codexOutcomeAdmittedForPublication(
            initialOutcome: self.outcome(current),
            previousSnapshot: missingPrevious ? nil : previous,
            previousSourceLabel: "oauth",
            missingWindowBackfillSnapshot: previous,
            fetchConfirmation: { self.outcome(confirmation) })
        let published = try #require(admission.outcome).result.get().usage
        #expect(published.loginMethod(for: .codex) == "pro")
        #expect(published.secondary?.usedPercent == Double(usedPercent))
        #expect(published.secondary?.resetsAt == current.secondary?.resetsAt)
        #expect(admission.pendingCandidate == nil)
    }

    @Test(arguments: ["plus", " PLUS ", ""])
    func `same or unknown token plan cannot discard previous quota evidence`(plan: String) async throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let current = try self.snapshot(plan: plan, usedPercent: 0, offset: 10, resetOffset: 3600)
        let admission = await UsageStore.codexOutcomeAdmittedForPublication(
            initialOutcome: self.outcome(current),
            previousSnapshot: previous,
            previousSourceLabel: "oauth",
            missingWindowBackfillSnapshot: previous,
            fetchConfirmation: { self.outcome(current) })
        #expect(admission.outcome == nil)
    }

    @Test(arguments: ["plus", ""], [false, true])
    func `near zero confirmation must retain the initial plan`(plan: String, hasPrevious: Bool) async throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let initial = try self.snapshot(plan: "pro", usedPercent: 0, offset: 10, resetOffset: 3600)
        let confirmation = try self.snapshot(plan: plan, usedPercent: 0, offset: 20, resetOffset: 3600)
        let admission = await UsageStore.codexOutcomeAdmittedForPublication(
            initialOutcome: self.outcome(initial),
            previousSnapshot: hasPrevious ? previous : nil,
            previousSourceLabel: "oauth",
            missingWindowBackfillSnapshot: hasPrevious ? previous : nil,
            fetchConfirmation: { self.outcome(confirmation) })
        #expect(admission.outcome == nil)
        #expect(admission.pendingCandidate == nil)
    }

    @Test
    func `fresh nonzero confirmation can publish its own plan`() async throws {
        let initial = try self.snapshot(plan: "pro", usedPercent: 0, offset: 10, resetOffset: 3600)
        let confirmation = try self.snapshot(plan: "plus", usedPercent: 5, offset: 20, resetOffset: 3600)
        let admission = await UsageStore.codexOutcomeAdmittedForPublication(
            initialOutcome: self.outcome(initial),
            previousSnapshot: nil,
            previousSourceLabel: nil,
            missingWindowBackfillSnapshot: nil,
            fetchConfirmation: { self.outcome(confirmation) })
        let published = try #require(admission.outcome).result.get().usage
        #expect(published.loginMethod(for: .codex) == "plus")
        #expect(published.secondary?.usedPercent == 5)
    }

    @Test(arguments: [false, true])
    func `older or incomplete new plan cannot discard previous quota evidence`(older: Bool) async throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let current = try self.snapshot(plan: "pro", usedPercent: 0, offset: older ? -1 : 10, resetOffset: 3600)
            .withDataConfidence(older ? .exact : .unknown)
        let admission = await UsageStore.codexOutcomeAdmittedForPublication(
            initialOutcome: self.outcome(current),
            previousSnapshot: previous,
            previousSourceLabel: "oauth",
            missingWindowBackfillSnapshot: previous,
            fetchConfirmation: { self.outcome(current) })
        #expect(admission.outcome == nil)
    }

    // MARK: - Jones: plan invalidation is scoped to the same account

    @Test
    func `plan change is detected only for the same account`() throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let upgraded = try self.snapshot(plan: "pro", usedPercent: 5, offset: 10, resetOffset: 3600)
        let otherAccount = try self.snapshot(
            plan: "pro", usedPercent: 5, offset: 10, resetOffset: 3600, email: "other@example.com")
        let sameAccountCased = try self.snapshot(
            plan: "pro", usedPercent: 5, offset: 10, resetOffset: 3600, email: " FIXTURE@Example.com ")

        #expect(UsageStore.codexPlanChanged(from: previous, to: upgraded))
        #expect(UsageStore.codexPlanChanged(from: previous, to: sameAccountCased))
        #expect(!UsageStore.codexPlanChanged(from: previous, to: otherAccount))
        #expect(!UsageStore.codexPlanChanged(from: nil, to: upgraded))
        #expect(!UsageStore.codexPlanChanged(from: previous, to: previous))
        #expect(UsageStore.codexResetBackfillSource(previous, for: upgraded) == nil)
        #expect(UsageStore.codexResetBackfillSource(previous, for: otherAccount) != nil)
    }

    @Test
    func `distinct account IDs are not one account even with a shared email`() throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
            .withCodexAccountID("workspace-personal")
        let teamWorkspace = try self.snapshot(plan: "team", usedPercent: 5, offset: 10, resetOffset: 3600)
            .withCodexAccountID("workspace-team")
        let samePersonal = try self.snapshot(plan: "pro", usedPercent: 5, offset: 10, resetOffset: 3600)
            .withCodexAccountID("workspace-personal")

        #expect(!UsageStore.codexPlanChanged(from: previous, to: teamWorkspace))
        #expect(UsageStore.codexPlanChanged(from: previous, to: samePersonal))
    }

    @Test
    func `one account plan change keeps another account's reset backfill`() throws {
        let upgradingCached = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let upgradingCurrent = try self.snapshot(plan: "pro", usedPercent: 5, offset: 10, resetOffset: 3600)
            .with(primary: nil, secondary: nil)
        let steadyCached = try self.snapshot(
            plan: "plus", usedPercent: 40, offset: 0, resetOffset: 86400, email: "steady@example.com")
        let steadyCurrent = try self.snapshot(
            plan: "plus", usedPercent: 41, offset: 10, resetOffset: 86400, email: "steady@example.com")
            .with(primary: nil, secondary: nil)

        #expect(UsageStore.codexBackfillingResetWindows(upgradingCurrent, from: upgradingCached).secondary == nil)
        #expect(UsageStore.codexMergedResetBackfillSnapshot([upgradingCached], samePlanAs: upgradingCurrent) == nil)

        let steadyBackfilled = UsageStore.codexBackfillingResetWindows(steadyCurrent, from: steadyCached)
        #expect(steadyBackfilled.secondary?.usedPercent == 40)
        #expect(UsageStore.codexMergedResetBackfillSnapshot(
            [steadyCached, upgradingCached],
            samePlanAs: steadyCurrent) != nil)
    }

    @Test
    func `another account's newer plan cannot drop this account's publication baseline`() throws {
        let previous = try self.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let otherAccount = try self.snapshot(
            plan: "pro", usedPercent: 0, offset: 10, resetOffset: 3600, email: "other@example.com")
        #expect(!UsageStore.codexVerifiedPlanChange(
            initialResult: self.result(otherAccount),
            initialSnapshot: otherAccount,
            planBaseline: previous,
            cachedBaseline: previous))

        let upgraded = try self.snapshot(plan: "pro", usedPercent: 0, offset: 10, resetOffset: 3600)
        #expect(UsageStore.codexVerifiedPlanChange(
            initialResult: self.result(upgraded),
            initialSnapshot: upgraded,
            planBaseline: previous,
            cachedBaseline: previous))
    }

    // MARK: - Jones: HTTP 403 presentation

    @Test
    func `permission denial is not presented as an expired sign in`() {
        let message = CodexOAuthFetchError.serverError(403, #"{"detail":"Unauthorized for this workspace"}"#)
            .localizedDescription
        #expect(CodexAccountHealth.status(forError: message) == .unavailable)
        #expect(CodexUIErrorMapper.userFacingMessage(message) == message)
        #expect(CodexAccountHealth.status(forError: CodexOAuthFetchError.unauthorized.localizedDescription)
            == .needsReauth)
        #expect(CodexAccountHealth.status(forError: "Codex API error 403: workspace deactivated")
            == .workspaceDeactivated)
    }

    // MARK: - Fixtures

    fileprivate func snapshot(
        plan: String,
        usedPercent: Int,
        offset: Int,
        resetOffset: Int,
        email: String = "fixture@example.com") throws -> UsageSnapshot
    {
        let epoch = self.epoch
        let payload = try JSONSerialization.data(withJSONObject: [
            "email": email,
            "https://api.openai.com/auth": ["chatgpt_plan_type": plan],
        ]).base64EncodedString()
        let credentials = CodexOAuthCredentials(
            accessToken: "fixture-access",
            refreshToken: "fixture-refresh",
            idToken: "fixture.\(payload).signature",
            accountId: "fixture-account",
            lastRefresh: nil)
        let body = """
        {"rate_limit":{"primary_window":{"used_percent":5,"reset_at":\(epoch + 3600),
        "limit_window_seconds":18000},"secondary_window":{"used_percent":\(usedPercent),
        "reset_at":\(epoch + resetOffset),"limit_window_seconds":604800}}}
        """
        let response = try JSONDecoder().decode(CodexUsageResponse.self, from: Data(body.utf8))
        let reconciled = try #require(CodexReconciledState.fromOAuth(
            response: response,
            credentials: credentials,
            updatedAt: Date(timeIntervalSince1970: Double(epoch + offset))))
        return reconciled.toUsageSnapshot().withDataConfidence(.exact)
    }

    private func result(_ snapshot: UsageSnapshot) -> ProviderFetchResult {
        ProviderFetchResult(
            usage: snapshot,
            credits: nil,
            dashboard: nil,
            sourceLabel: "oauth",
            strategyID: "codex.oauth",
            strategyKind: .oauth)
    }

    private func outcome(_ snapshot: UsageSnapshot) -> ProviderFetchOutcome {
        ProviderFetchOutcome(result: .success(self.result(snapshot)), attempts: [])
    }
}

extension UsageSnapshot {
    fileprivate func withCodexAccountID(_ accountID: String) -> UsageSnapshot {
        let identity = self.identity(for: .codex)
        return UsageSnapshot(
            primary: self.primary,
            secondary: self.secondary,
            tertiary: self.tertiary,
            updatedAt: self.updatedAt,
            identity: ProviderIdentitySnapshot(
                providerID: .codex,
                accountEmail: identity?.accountEmail,
                accountOrganization: identity?.accountOrganization,
                loginMethod: identity?.loginMethod,
                accountID: accountID))
            .withDataConfidence(self.dataConfidence)
    }
}

@MainActor
extension CodexAccountScopedRefreshTests {
    @Test
    func `subscription upgrade publishes new plan and quota without disabling Codex`() async throws {
        let suite = "CodexPlanTransitionPublicationTests-upgrade"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings._test_liveSystemCodexAccount = self.weeklyResetLiveAccount(
            email: "fixture@example.com", identity: .providerAccount(id: "fixture-account"))
        defer { settings._test_liveSystemCodexAccount = nil }
        let fixture = CodexPlanTransitionPublicationTests()
        let previous = try fixture.snapshot(plan: "plus", usedPercent: 80, offset: 0, resetOffset: 86400)
        let current = try fixture.snapshot(plan: "pro", usedPercent: 0, offset: 10, resetOffset: 3600)
        let confirmation = try fixture.snapshot(plan: "pro", usedPercent: 0, offset: 20, resetOffset: 3600)
        let store = self.makeCodexWeeklyPublicationStore(settings: settings, suite: suite)
        _ = await self.seedCodexWeeklyPublicationState(
            store: store, settings: settings, snapshot: previous, error: nil)
        store.lastSourceLabels[.codex] = "oauth"
        let loader = SequencedCodexSnapshotLoader(steps: [.success(current), .success(confirmation)])
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { _ in
            try await loader.load()
        }

        await store.refreshProvider(.codex, allowDisabled: true)

        #expect(store.snapshots[.codex]?.loginMethod(for: .codex) == "pro")
        #expect(store.snapshots[.codex]?.secondary?.usedPercent == 0)
        #expect(store.lastKnownResetSnapshots[.codex]?.loginMethod(for: .codex) == "pro")
        #expect(store.errors[.codex] == nil)
        #expect(await loader.callCount == 2)
    }
}
