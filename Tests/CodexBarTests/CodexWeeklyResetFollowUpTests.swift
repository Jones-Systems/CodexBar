import Foundation
import os.lock
import Testing
@testable import CodexBar
@testable import CodexBarCore

@MainActor
extension CodexAccountScopedRefreshTests {
    @Test(arguments: [CodexUsageDataSource.cli, .auto], [false, true])
    func `CLI usage at zero publishes after a second observation`(
        source: CodexUsageDataSource,
        hasPriorUsage: Bool) async throws
    {
        let suite = "CodexWeeklyResetFollowUpTests-cli-zero-\(source)-\(hasPriorUsage)"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = source
        let home = CodexCredentialFixtures.root.appendingPathComponent("cli-home", isDirectory: true)
        let email = "cli-weekly@example.test"
        try Self.writeCodexAuthFile(homeURL: home, email: email, plan: "Pro", accountId: "cli-workspace")
        let disk = FileCodexAccountUsageSnapshotStore(
            fileURL: CodexCredentialFixtures.root.appendingPathComponent("cli-cached-usage.json"))
        settings._test_codexReconciliationEnvironment = ["CODEX_HOME": home.path]
        let account = try #require(settings.codexVisibleAccountProjection.visibleAccounts.first { $0.isLive })
        try #require(account.authFingerprint != nil)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        if hasPriorUsage {
            let prior = self.codexWeeklySnapshot(
                email: email, weeklyUsedPercent: 81, weeklyReset: now, updatedAt: now.addingTimeInterval(-300))
            disk.store([.init(account: account, snapshot: prior, error: nil, sourceLabel: "codex-cli")])
        }
        let boundary = now.addingTimeInterval(7 * 86400)
        let initial = self.codexWeeklySnapshot(
            email: email, weeklyUsedPercent: 0, weeklyReset: boundary, updatedAt: now)
        let confirmation = self.codexWeeklySnapshot(
            email: email, weeklyUsedPercent: 0, weeklyReset: boundary, updatedAt: now.addingTimeInterval(1))
        let loader = SequencedCodexSnapshotLoader(steps: [.success(initial), .success(confirmation)])
        let store = self.makeCodexWeeklyPublicationStore(
            settings: settings, suite: suite, snapshotStore: disk, codexHomeOverride: home)
        let base = try #require(store.providerSpecs[.codex])
        // The real CLI strategy returns no credential fingerprint, including when Auto falls back to it.
        let cli = TestCodexFetchStrategy(
            loader: { try await loader.load() }, id: "codex.cli", kind: .cli, sourceLabel: "codex-cli")
        store.providerSpecs[.codex] = Self.makeCodexProviderSpec(baseSpec: base) { _ in [cli] }

        await store.refreshProvider(.codex, allowDisabled: true)

        #expect(await loader.callCount == 2)
        #expect(store.snapshots[.codex]?.updatedAt == confirmation.updatedAt)
        #expect(store.snapshots[.codex]?.secondary?.usedPercent == 0)
        #expect(store.lastSourceLabels[.codex] == "codex-cli")
        #expect(disk.load(for: [account]).first?.weeklyResetCandidate == nil)
    }

    @Test(arguments: [ProviderFetchKind.cli, .oauth, .apiToken], [nil, "other-credential"] as [String?])
    func `OAuth and PAT confirmation reads require matching fingerprints`(
        initialKind: ProviderFetchKind,
        invalidFingerprint: String?) async
    {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let boundary = now.addingTimeInterval(7 * 86400)
        let initial = self.codexWeeklySnapshot(
            email: "weekly@example.test", weeklyUsedPercent: 0, weeklyReset: boundary, updatedAt: now)
        let confirmation = self.codexWeeklySnapshot(
            email: "weekly@example.test",
            weeklyUsedPercent: 0,
            weeklyReset: boundary,
            updatedAt: now.addingTimeInterval(1))
        let binding = CodexWeeklyResetCredentialBinding(selectionSource: .liveSystem, authFingerprint: "selected")
        let expectedFingerprint = initialKind == .apiToken ? "ambient-pat" : "selected"
        func outcome(_ usage: UsageSnapshot, kind: ProviderFetchKind, fingerprint: String?) -> ProviderFetchOutcome {
            let (id, label) = switch kind {
            case .apiToken: ("codex.pat", "pat")
            case .oauth: ("codex.oauth", "oauth")
            default: ("codex.cli", "codex-cli")
            }
            return ProviderFetchOutcome(result: .success(ProviderFetchResult(
                usage: usage,
                credits: nil,
                dashboard: nil,
                sourceLabel: label,
                strategyID: id,
                strategyKind: kind,
                codexAuthFingerprint: fingerprint)), attempts: [])
        }
        let first = outcome(initial, kind: initialKind, fingerprint: initialKind == .cli ? nil : expectedFingerprint)
        let confirmationKind: ProviderFetchKind = initialKind == .apiToken ? .apiToken : .oauth
        for fingerprint in [expectedFingerprint, invalidFingerprint] {
            let second = outcome(confirmation, kind: confirmationKind, fingerprint: fingerprint)
            let admission = await UsageStore.codexOutcomeAdmittedForPublication(
                initialOutcome: first,
                previousSnapshot: nil,
                previousSourceLabel: nil,
                missingWindowBackfillSnapshot: nil,
                credentialBinding: binding,
                observedAt: now,
                fetchConfirmation: { second })
            #expect(admission.requiresCurrentCredential)
            #expect((admission.outcome != nil) == (fingerprint == expectedFingerprint))
            #expect(admission.pendingCandidate == nil)
        }
    }

    @Test(arguments: [CodexOAuthCredentialSource.legacyCodexHome, .openCode], ExternalOAuthConfirmationCase.allCases)
    func `external OAuth usage at zero requires two reads under the same credential`(
        source: CodexOAuthCredentialSource,
        scenario: ExternalOAuthConfirmationCase) async throws
    {
        let home = CodexCredentialFixtures.root
        let path = source == .legacyCodexHome ? ".config/codex" : ".local/share/opencode"
        let directory = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let auth = if source == .legacyCodexHome {
            """
            {"tokens":{"access_token":"fixture-token","refresh_token":"fixture-refresh"},
             "last_refresh":"2099-01-01T00:00:00Z"}
            """
        } else {
            #"{"openai":{"type":"oauth","access":"fixture-token","expires":4102444800000}}"#
        }
        let authFile = directory.appendingPathComponent("auth.json")
        let authData = Data(auth.utf8)
        try authData.write(to: authFile)
        let fingerprint = CodexAuthFingerprint.fingerprint(data: authData)
        let browserDetection = BrowserDetection(homeDirectory: home.path, cacheTTL: 0)
        let context = ProviderFetchContext(
            runtime: .app,
            sourceMode: .oauth,
            includeCredits: false,
            webTimeout: 1,
            webDebugDumpHTML: false,
            verbose: false,
            env: [:],
            settings: nil,
            fetcher: UsageFetcher(environment: [:]),
            claudeFetcher: ClaudeUsageFetcher(browserDetection: browserDetection),
            browserDetection: browserDetection)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let boundary = now.addingTimeInterval(7 * 86400)
        let initial = self.codexWeeklySnapshot(
            email: "external@example.test", weeklyUsedPercent: 0, weeklyReset: boundary, updatedAt: now)
        let confirmed = self.codexWeeklySnapshot(
            email: "external@example.test",
            weeklyUsedPercent: 0,
            weeklyReset: boundary,
            updatedAt: now.addingTimeInterval(1))
        let transport = ProviderHTTPTransportStub { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            if url.path.hasSuffix("/rate-limit-reset-credits") {
                return (Data(#"{"credits":[]}"#.utf8), response)
            }
            try #require(url.path.hasSuffix("/usage"))
            let body = """
            {"plan_type":"pro","rate_limit":{"secondary_window":
              {"used_percent":0,"reset_at":\(Int(boundary.timeIntervalSince1970)),"limit_window_seconds":604800}}}
            """
            return (Data(body.utf8), response)
        }
        let fetch: @Sendable (UsageSnapshot, Bool) async -> ProviderFetchOutcome = { usage, rotate in
            do {
                if rotate {
                    let replacement = auth.replacingOccurrences(of: "fixture-token", with: "rotated-token")
                    try Data(replacement.utf8).write(to: authFile, options: .atomic)
                }
                let loaded = try CodexOAuthCredentialsStore.loadForUsageWithFingerprint(
                    env: [:], allowExternalSources: true, homeDirectory: home)
                #expect(loaded.credentials.source == source)
                try #require(loaded.authFingerprint != nil)
                #expect((loaded.authFingerprint == fingerprint) == !rotate)
                let result = try await CodexOAuthFetchStrategy._fetchForTesting(
                    context: context, credentials: loaded.credentials, authFingerprint: loaded.authFingerprint)
                return ProviderFetchOutcome(result: .success(result), attempts: []).replacingUsage(usage)
            } catch {
                Issue.record("Fixture OAuth fetch failed: \(error)")
                return ProviderFetchOutcome(result: .failure(error), attempts: [])
            }
        }

        let admission = await CodexAuthenticatedHTTPTransport.$overrideForTesting.withValue(transport) {
            await UsageStore.codexOutcomeAdmittedForPublication(
                initialOutcome: fetch(initial, false),
                previousSnapshot: nil,
                previousSourceLabel: nil,
                missingWindowBackfillSnapshot: nil,
                credentialBinding: .init(
                    selectionSource: .liveSystem, authFingerprint: scenario == .nativeSelected ? fingerprint : nil),
                observedAt: now,
                fetchConfirmation: { await fetch(confirmed, scenario == .rotated) })
        }

        let usageTokens = await transport.requests().filter { $0.url?.path.hasSuffix("/usage") == true }
            .compactMap { $0.value(forHTTPHeaderField: "Authorization") }
        switch scenario {
        case .matching:
            #expect(usageTokens == ["Bearer fixture-token", "Bearer fixture-token"])
            let published = try #require(admission.outcome)
            let result = try published.result.get()
            #expect(result.usage.secondary?.usedPercent == 0)
            #expect(result.usage.updatedAt == confirmed.updatedAt)
        case .rotated:
            #expect(usageTokens == ["Bearer fixture-token", "Bearer rotated-token"])
            #expect(admission.outcome == nil)
        case .nativeSelected:
            #expect(usageTokens == ["Bearer fixture-token"])
            #expect(admission.outcome == nil)
        }
        #expect(admission.requiresCurrentCredential)
        #expect(admission.pendingCandidate == nil)
    }

    @Test
    func `idle account reset gets one delayed confirmation after switching away`() async throws {
        let suite = "CodexWeeklyResetFollowUpTests-switch-away"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .fiveMinutes
        settings.codexCookieSource = .off
        settings.multiAccountMenuLayout = .segmented
        let email = "weekly-follow-up@example.com"
        let accountID = UUID()
        let siblingID = UUID()
        let root = CodexCredentialFixtures.root.appendingPathComponent(UUID().uuidString)
        let accountHome = root.appendingPathComponent("candidate")
        let siblingHome = root.appendingPathComponent("sibling")
        let account = try self.makeManagedCodexWeeklyPublicationAccount(
            id: accountID,
            email: email,
            workspaceID: "candidate-workspace",
            workspaceLabel: "Candidate",
            homeURL: accountHome)
        let sibling = try self.makeManagedCodexWeeklyPublicationAccount(
            id: siblingID,
            email: email,
            workspaceID: "sibling-workspace",
            workspaceLabel: "Sibling",
            homeURL: siblingHome)
        let accountStoreURL = try self.makeManagedAccountStoreURL(accounts: [account, sibling])
        defer {
            settings._test_managedCodexAccountStoreURL = nil
            try? FileManager.default.removeItem(at: accountStoreURL)
            try? FileManager.default.removeItem(at: root)
        }
        settings._test_managedCodexAccountStoreURL = accountStoreURL
        settings.codexActiveSource = .managedAccount(id: accountID)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = OSAllocatedUnfairLock(initialState: now)
        let boundary = now.addingTimeInterval(7 * 24 * 60 * 60)
        func snapshot(_ used: Double, at date: Date) -> UsageSnapshot {
            self.codexWeeklySnapshot(
                email: email,
                weeklyUsedPercent: used,
                weeklyReset: boundary,
                updatedAt: date,
                sessionUsedPercent: 0,
                resetCredits: Self.followUpResetCredits(at: date, capturedAt: now, boundary: boundary),
                dataConfidence: .exact)
        }
        let prior = snapshot(5, at: now.addingTimeInterval(-2 * 24 * 60 * 60))
        let siblingUsage = snapshot(42, at: now.addingTimeInterval(-2))
        let initial = snapshot(0, at: now.addingTimeInterval(-1))
        let confirmation = snapshot(0, at: now)
        let repeated = snapshot(0, at: now.addingTimeInterval(1))
        let final = snapshot(0, at: now.addingTimeInterval(60))
        let projection = settings.codexVisibleAccountProjection
        let visibleAccount = try #require(projection.visibleAccounts.first { $0.storedAccountID == accountID })
        let visibleSibling = try #require(projection.visibleAccounts.first { $0.storedAccountID == siblingID })
        let snapshotStore = RecordingCodexAccountUsageSnapshotStore(initialSnapshots: [
            .init(account: visibleAccount, snapshot: prior, error: nil, sourceLabel: "oauth"),
            .init(account: visibleSibling, snapshot: siblingUsage, error: nil, sourceLabel: "oauth"),
        ])
        let store = self.makeCodexWeeklyPublicationStore(
            settings: settings, suite: suite, snapshotStore: snapshotStore)
        let loader = SequencedCodexSnapshotLoader(steps: [
            .success(initial), .success(confirmation), .success(repeated), .success(final),
        ])
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { context in
            #expect(context.env["CODEX_HOME"] == accountHome.path)
            if clock.withLock({ $0 }) == final.updatedAt {
                #expect(ProviderInteractionContext.current == .background)
            }
            return try await loader.load()
        }
        let gate = CodexWeeklyFollowUpGate()
        let observationDate: @Sendable () -> Date = { clock.withLock { $0 } }
        let sleep: @Sendable (Duration) async throws -> Void = { delay in
            #expect(delay == .seconds(60))
            await gate.wait()
        }
        try await CodexWeeklyResetConfirmation.$observationDateProviderOverride.withValue(observationDate) {
            try await CodexWeeklyResetConfirmation.$followUpSleepOverride.withValue(sleep) {
                await ProviderInteractionContext.$current.withValue(.userInitiated) {
                    await store.refreshProvider(.codex, allowDisabled: true)
                }
                #expect(store.snapshots[.codex]?.secondary?.usedPercent == 5)
                #expect(await loader.callCount == 2)
                #expect(store.codexAccountSnapshots.first { $0.id == visibleAccount.id }?
                    .weeklyResetCandidate?.createdAt == now)
                let followUp = try #require(store.codexWeeklyResetFollowUps[visibleAccount.id])
                await store.refreshProvider(.codex, allowDisabled: true)
                #expect(store.codexWeeklyResetFollowUps.count == 1)
                #expect(store.codexWeeklyResetFollowUps[visibleAccount.id]?.createdAt == now)
                #expect(store.codexAccountSnapshots.first { $0.id == visibleAccount.id }?
                    .weeklyResetCandidate?.createdAt == now)

                settings.codexActiveSource = .managedAccount(id: siblingID)
                _ = store.prepareCodexAccountScopedRefreshIfNeeded()
                store.snapshots[.codex] = siblingUsage
                store.lastKnownResetSnapshots[.codex] = siblingUsage
                let siblingRowBefore = store.codexAccountSnapshots.first { $0.id == visibleSibling.id }
                clock.withLock { $0 = now.addingTimeInterval(60) }
                await gate.resume()
                await followUp.task.value

                #expect(await loader.callCount == 4)
                #expect(await gate.waitCount == 1)
                #expect(store.codexWeeklyResetFollowUps.isEmpty)
                // The follow-up never publishes the candidate account's data to the newly selected account.
                #expect(store.snapshots[.codex]?.updatedAt == siblingUsage.updatedAt)
                #expect(store.snapshots[.codex]?.secondary?.usedPercent == 42)
                let refreshed = try #require(store.codexAccountSnapshots.first { $0.id == visibleAccount.id })
                #expect(refreshed.snapshot?.updatedAt == final.updatedAt)
                #expect(refreshed.snapshot?.secondary?.usedPercent == 0)
                #expect(refreshed.weeklyResetCandidate == nil)
                let siblingRow = store.codexAccountSnapshots.first { $0.id == visibleSibling.id }
                #expect(siblingRow?.snapshot?.updatedAt == siblingRowBefore?.snapshot?.updatedAt)
                #expect(siblingRow?.snapshot?.secondary?.usedPercent == 42)
                #expect(snapshotStore.storedSnapshots.first { $0.id == visibleAccount.id }?
                    .snapshot?.updatedAt == final.updatedAt)
            }
        }
    }

    @Test(arguments: CodexWeeklyFollowUpStop.allCases)
    func `pending weekly confirmation stops when its scope or policy changes`(
        change: CodexWeeklyFollowUpStop) async throws
    {
        let suite = "CodexWeeklyResetFollowUpTests-stop-\(change)"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = .oauth
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = OSAllocatedUnfairLock(initialState: now)
        let email = "pending-follow-up@example.com"
        func account(fingerprint: String) -> ObservedSystemCodexAccount {
            ObservedSystemCodexAccount(
                email: email,
                workspaceAccountID: "pending-workspace",
                authFingerprint: fingerprint,
                codexHomePath: CodexCredentialFixtures.root.appendingPathComponent("pending-home").path,
                observedAt: now,
                identity: .providerAccount(id: "pending-workspace"))
        }
        settings._test_liveSystemCodexAccount = account(fingerprint: "original-token-material")
        defer { settings._test_liveSystemCodexAccount = nil }
        let store = self.makeCodexWeeklyPublicationStore(settings: settings, suite: suite)
        let visible = try #require(settings.codexVisibleAccountProjection.visibleAccounts.first)
        let previous = self.codexWeeklySnapshot(
            email: email,
            weeklyUsedPercent: 5,
            weeklyReset: now.addingTimeInterval(86400),
            updatedAt: now.addingTimeInterval(-86400),
            dataConfidence: .exact)
        let low = self.codexWeeklySnapshot(
            email: email,
            weeklyUsedPercent: 0,
            weeklyReset: now.addingTimeInterval(86400),
            updatedAt: now,
            dataConfidence: .exact)
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: now, snapshot: low, credentialBinding: visible.weeklyResetCredentialBinding)
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { _ in
            Issue.record("Invalidated follow-up must not fetch")
            return low
        }
        let gate = CodexWeeklyFollowUpGate()
        let observationDate: @Sendable () -> Date = { clock.withLock { $0 } }
        let sleep: @Sendable (Duration) async throws -> Void = { _ in await gate.wait() }
        try await CodexWeeklyResetConfirmation.$observationDateProviderOverride.withValue(observationDate) {
            try await CodexWeeklyResetConfirmation.$followUpSleepOverride.withValue(sleep) {
                store.persistCodexWeeklyResetPublicationCandidate(
                    candidate, expectedGuard: store.freshCodexAccountScopedRefreshGuard(), previousSnapshot: previous)
                let followUp = try #require(store.codexWeeklyResetFollowUps[visible.id])
                switch change {
                case .credentials:
                    settings._test_liveSystemCodexAccount = account(fingerprint: "replacement-token-material")
                case .cli:
                    settings.codexUsageDataSource = .cli
                case .pat:
                    settings.codexUsageDataSource = .pat
                case .disabled:
                    let metadata = ProviderDescriptorRegistry.descriptor(for: .codex).metadata
                    settings.setProviderEnabled(provider: .codex, metadata: metadata, enabled: false)
                    store.clearProviderState(.codex)
                case .expired:
                    break
                }
                clock.withLock { $0 = now.addingTimeInterval(change == .expired ? 1801 : 60) }
                await gate.resume()
                await followUp.task.value
                #expect(store.codexWeeklyResetFollowUps.isEmpty)
            }
        }
    }

    @Test
    func `fleet alias follow-up stays bound to its seat and keeps the fleet forecast complete`() async throws {
        let fixture = try self.makeFleetAliasFollowUpFixture(
            suite: "CodexWeeklyResetFollowUpTests-fleet-alias", sharedSeat: false)
        let settings = fixture.settings
        let store = fixture.store
        let clock = fixture.clock
        let firstPath = fixture.firstHome.path
        let fetches = OSAllocatedUnfairLock(initialState: [String]())
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { context in
            let home = context.env["CODEX_HOME"] ?? "missing"
            fetches.withLock { $0.append(home) }
            #expect(ProviderInteractionContext.current == .background)
            // The confirmation read is an exact zero-use weekly window for the original alias seat only.
            return fixture.snapshot(0, clock.withLock { $0 })
        }
        let forecastBefore = try #require(self.codexFleetForecast(settings: settings, store: store))
        #expect(forecastBefore.reportingCount == 2)
        #expect(forecastBefore.summedRemainingPercent == 95 + 58)

        let gate = CodexWeeklyFollowUpGate()
        let observationDate: @Sendable () -> Date = { clock.withLock { $0 } }
        let sleep: @Sendable (Duration) async throws -> Void = { _ in await gate.wait() }
        try await CodexWeeklyResetConfirmation.$observationDateProviderOverride.withValue(observationDate) {
            try await CodexWeeklyResetConfirmation.$followUpSleepOverride.withValue(sleep) {
                store.persistCodexWeeklyResetPublicationCandidate(
                    fixture.candidate,
                    expectedGuard: store.freshCodexAccountScopedRefreshGuard(),
                    previousSnapshot: fixture.prior)
                let followUp = try #require(store.codexWeeklyResetFollowUps[fixture.first.id])
                // Pending evidence never feeds the fleet forecast before confirmation.
                let forecastPending = try #require(self.codexFleetForecast(settings: settings, store: store))
                #expect(forecastPending == forecastBefore)

                settings.codexActiveSource = .profileHome(path: fixture.secondHome.path)
                _ = store.prepareCodexAccountScopedRefreshIfNeeded()
                store.snapshots[.codex] = fixture.siblingUsage
                store.lastKnownResetSnapshots[.codex] = fixture.siblingUsage
                clock.withLock { $0 = fixture.now.addingTimeInterval(60) }
                await gate.resume()
                await followUp.task.value
            }
        }

        let fetchedHomes = fetches.withLock { $0 }
        #expect(!fetchedHomes.isEmpty)
        #expect(fetchedHomes.allSatisfy { $0 == firstPath })
        #expect(store.codexWeeklyResetFollowUps.isEmpty)
        #expect(store.snapshots[.codex]?.updatedAt == fixture.siblingUsage.updatedAt)
        let refreshed = try #require(store.codexAccountSnapshots.first { $0.id == fixture.first.id })
        #expect(refreshed.snapshot?.secondary?.usedPercent == 0)
        #expect(refreshed.weeklyResetCandidate == nil)
        let siblingRow = try #require(store.codexAccountSnapshots.first { $0.id == fixture.second.id })
        #expect(siblingRow.snapshot?.updatedAt == fixture.siblingUsage.updatedAt)
        let forecastAfter = try #require(self.codexFleetForecast(settings: settings, store: store))
        #expect(forecastAfter.reportingCount == 2)
        #expect(!forecastAfter.isPartial)
        #expect(forecastAfter.summedRemainingPercent == 100 + 58)
    }

    @Test
    func `stale fleet alias stops a pending follow-up without touching sibling rows`() async throws {
        // Both aliases share one seat, so only the alias binding separates them.
        let fixture = try self.makeFleetAliasFollowUpFixture(
            suite: "CodexWeeklyResetFollowUpTests-stale-alias", sharedSeat: true)
        let store = fixture.store
        let clock = fixture.clock
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { _ in
            Issue.record("A stale alias follow-up must not fetch")
            return fixture.snapshot(0, clock.withLock { $0 })
        }
        let gate = CodexWeeklyFollowUpGate()
        let observationDate: @Sendable () -> Date = { clock.withLock { $0 } }
        let sleep: @Sendable (Duration) async throws -> Void = { _ in await gate.wait() }
        try await CodexWeeklyResetConfirmation.$observationDateProviderOverride.withValue(observationDate) {
            try await CodexWeeklyResetConfirmation.$followUpSleepOverride.withValue(sleep) {
                store.persistCodexWeeklyResetPublicationCandidate(
                    fixture.candidate,
                    expectedGuard: store.freshCodexAccountScopedRefreshGuard(),
                    previousSnapshot: fixture.prior)
                let followUp = try #require(store.codexWeeklyResetFollowUps[fixture.first.id])
                // The alias home now holds a different login, so the bound seat is no longer current.
                try Self.writeCodexAuthFile(
                    homeURL: fixture.firstHome,
                    email: "replacement-seat@example.test",
                    plan: "Pro",
                    accountId: "replacement-workspace")
                clock.withLock { $0 = fixture.now.addingTimeInterval(60) }
                await gate.resume()
                await followUp.task.value
            }
        }
        #expect(store.codexWeeklyResetFollowUps.isEmpty)
        let siblingRow = try #require(store.codexAccountSnapshots.first { $0.id == fixture.second.id })
        #expect(siblingRow.snapshot?.updatedAt == fixture.siblingUsage.updatedAt)
        #expect(siblingRow.snapshot?.secondary?.usedPercent == 42)
    }

    @Test
    func `relaunched persisted candidate gets one follow-up after the first retained refresh`() async throws {
        let suite = "CodexWeeklyResetFollowUpTests-relaunch"
        let email = "relaunch-follow-up@example.com"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings._test_liveSystemCodexAccount = self.weeklyResetLiveAccount(
            email: email,
            identity: .providerAccount(id: "acct-relaunch-follow-up"))
        defer { settings._test_liveSystemCodexAccount = nil }
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let clock = OSAllocatedUnfairLock(initialState: now)
        let priorBoundary = now.addingTimeInterval(2 * 24 * 60 * 60)
        let boundary = priorBoundary.addingTimeInterval(7 * 24 * 60 * 60)
        func snapshot(_ used: Double, reset: Date, at date: Date) -> UsageSnapshot {
            self.codexWeeklySnapshot(
                email: email,
                weeklyUsedPercent: used,
                weeklyReset: reset,
                updatedAt: date,
                resetCredits: Self.followUpResetCredits(at: date, capturedAt: now, boundary: boundary),
                dataConfidence: .exact)
        }
        let prior = snapshot(81, reset: priorBoundary, at: now.addingTimeInterval(-600))
        let confirmedLow = snapshot(0, reset: boundary, at: now.addingTimeInterval(-10))
        let retained = snapshot(0, reset: boundary, at: now)
        let final = snapshot(0, reset: boundary, at: now.addingTimeInterval(50))
        let visible = try #require(settings.codexVisibleAccountProjection.visibleAccounts.first)
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: now.addingTimeInterval(-11),
            createdAt: now.addingTimeInterval(-10),
            snapshot: confirmedLow,
            credentialBinding: visible.weeklyResetCredentialBinding)
        let snapshotURL = TestFixtureScratch.root
            .appendingPathComponent("codex-weekly-follow-up-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: snapshotURL) }
        let snapshotStore = FileCodexAccountUsageSnapshotStore(fileURL: snapshotURL)
        snapshotStore.store([CodexAccountUsageSnapshot(
            account: visible,
            snapshot: prior,
            error: nil,
            sourceLabel: "oauth",
            credits: nil,
            weeklyResetCandidate: candidate)])

        let relaunched = self.makeCodexWeeklyPublicationStore(
            settings: settings, suite: suite, snapshotStore: snapshotStore)
        #expect(relaunched.codexAccountSnapshots.first?.weeklyResetCandidate?.createdAt == candidate.createdAt)
        #expect(relaunched.codexAccountSnapshots.first?.weeklyResetCandidate?.credentialBinding
            == visible.weeklyResetCredentialBinding)
        #expect(relaunched.codexWeeklyResetFollowUps.isEmpty)
        let loader = SequencedCodexSnapshotLoader(steps: [.success(retained), .success(final)])
        self.installContextualCodexProvider(on: relaunched, sourceLabel: "oauth", kind: .oauth) { _ in
            try await loader.load()
        }
        let gate = CodexWeeklyFollowUpGate()
        let observationDate: @Sendable () -> Date = { clock.withLock { $0 } }
        let sleep: @Sendable (Duration) async throws -> Void = { delay in
            #expect(delay == .seconds(50))
            await gate.wait()
        }
        try await CodexWeeklyResetConfirmation.$observationDateProviderOverride.withValue(observationDate) {
            try await CodexWeeklyResetConfirmation.$followUpSleepOverride.withValue(sleep) {
                await relaunched.refreshProvider(.codex, allowDisabled: true)
                #expect(await loader.callCount == 1)
                #expect(relaunched.snapshots[.codex]?.secondary?.usedPercent != 0)
                #expect(relaunched.codexAccountSnapshots.first?.weeklyResetCandidate?.createdAt
                    == candidate.createdAt)
                let followUp = try #require(relaunched.codexWeeklyResetFollowUps[visible.id])
                clock.withLock { $0 = final.updatedAt }
                await gate.resume()
                await followUp.task.value
            }
        }
        #expect(await loader.callCount == 2)
        #expect(await gate.waitCount == 1)
        #expect(relaunched.codexWeeklyResetFollowUps.isEmpty)
        #expect(relaunched.snapshots[.codex]?.updatedAt == final.updatedAt)
        #expect(relaunched.snapshots[.codex]?.secondary?.usedPercent == 0)
        #expect(relaunched.codexAccountSnapshots.first?.weeklyResetCandidate == nil)
        let persisted = try #require(snapshotStore.load(
            for: settings.codexVisibleAccountProjection.visibleAccounts).first)
        #expect(persisted.snapshot?.updatedAt == final.updatedAt)
        #expect(persisted.weeklyResetCandidate == nil)
    }

    @Test
    func `replacement credential keeps cached usage without reviving weekly confirmation evidence`() async throws {
        let suite = "CodexWeeklyResetFollowUpTests-credential-replacement"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = .oauth
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let email = "reset-replacement@example.com"
        let workspace = "reset-replacement-workspace"
        func account(fingerprint: String) -> ObservedSystemCodexAccount {
            ObservedSystemCodexAccount(
                email: email,
                workspaceAccountID: workspace,
                authFingerprint: fingerprint,
                codexHomePath: CodexCredentialFixtures.root.appendingPathComponent("replacement-home").path,
                observedAt: now,
                identity: .providerAccount(id: workspace))
        }
        settings._test_liveSystemCodexAccount = account(fingerprint: "original-fixture-fingerprint")
        defer { settings._test_liveSystemCodexAccount = nil }
        let originalAccount = try #require(settings.codexVisibleAccountProjection.visibleAccounts.first)
        let priorBoundary = now.addingTimeInterval(2 * 86400)
        let boundary = priorBoundary.addingTimeInterval(7 * 86400)
        func snapshot(_ used: Double, reset: Date, at date: Date) -> UsageSnapshot {
            self.codexWeeklySnapshot(
                email: email,
                weeklyUsedPercent: used,
                weeklyReset: reset,
                updatedAt: date,
                resetCredits: Self.followUpResetCredits(at: date, capturedAt: now, boundary: boundary),
                dataConfidence: .exact)
        }
        let prior = snapshot(81, reset: priorBoundary, at: now.addingTimeInterval(-600))
        let priorLow = snapshot(0, reset: boundary, at: now.addingTimeInterval(-120))
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: priorLow.updatedAt,
            snapshot: priorLow,
            credentialBinding: originalAccount.weeklyResetCredentialBinding)
        let currentLow = snapshot(0, reset: boundary, at: now)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: prior.updatedAt)
        let snapshotURL = TestFixtureScratch.root.appendingPathComponent("reset-replacement-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: snapshotURL) }
        let cached = CodexAccountUsageSnapshot(
            account: originalAccount,
            snapshot: prior,
            error: nil,
            sourceLabel: "oauth",
            credits: credits,
            weeklyResetCandidate: candidate)
        FileCodexAccountUsageSnapshotStore(fileURL: snapshotURL).store([cached])
        let snapshotStore = FileCodexAccountUsageSnapshotStore(fileURL: snapshotURL)
        let original = snapshotStore.load(for: [originalAccount]).first
        #expect(original?.weeklyResetCandidate?.createdAt == candidate.createdAt)

        settings._test_liveSystemCodexAccount = account(fingerprint: "replacement-fixture-fingerprint")
        let projection = settings.codexVisibleAccountProjection
        let replacement = try #require(projection.visibleAccounts.first)
        #expect(replacement.id == originalAccount.id)
        #expect(replacement.authFingerprint != originalAccount.authFingerprint)
        let reconciled = try #require(UsageStore.codexAccountSnapshots([cached], reconciledWith: projection).first)
        #expect(reconciled.snapshot?.updatedAt == prior.updatedAt)
        #expect(reconciled.weeklyResetCandidate == nil)

        let relaunched = self.makeCodexWeeklyPublicationStore(
            settings: settings, suite: suite, snapshotStore: snapshotStore)
        let row = try #require(relaunched.codexAccountSnapshots.first)
        #expect(row.snapshot?.updatedAt == prior.updatedAt)
        #expect(row.sourceLabel == "oauth")
        #expect(row.credits?.remaining == 7)
        #expect(row.weeklyResetCandidate == nil)

        // This observation could confirm the old candidate. Without it, a fresh corroboration is required.
        let loader = SequencedCodexSnapshotLoader(steps: [.success(currentLow), .failure("Confirmation unavailable")])
        self.installContextualCodexProvider(on: relaunched, sourceLabel: "oauth", kind: .oauth) { _ in
            try await loader.load()
        }
        let observationDate: @Sendable () -> Date = { now }
        await CodexWeeklyResetConfirmation.$observationDateProviderOverride.withValue(observationDate) {
            await relaunched.refreshProvider(.codex, allowDisabled: true)
        }
        #expect(await loader.callCount == 2)
        #expect(relaunched.snapshots[.codex]?.secondary?.usedPercent == 81)
        #expect(relaunched.codexWeeklyResetFollowUps.isEmpty)
    }

    @Test(arguments: [MultiAccountMenuLayout.stacked, .segmented])
    func `rotating the credential in flight preserves cached usage until fresh confirmation`(
        layout: MultiAccountMenuLayout) async throws
    {
        let fixture = try self.makeFleetAliasFollowUpFixture(
            suite: "CodexWeeklyResetFollowUpTests-in-flight-\(layout)", sharedSeat: false)
        let store = fixture.store
        fixture.settings.multiAccountMenuLayout = layout
        let snapshotStore = try #require(
            store.codexAccountUsageSnapshotStore as? RecordingCodexAccountUsageSnapshotStore)
        let index = try #require(store.codexAccountSnapshots.firstIndex { $0.id == fixture.first.id })
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: fixture.prior.updatedAt)
        store.codexAccountSnapshots[index] = CodexAccountUsageSnapshot(
            account: fixture.first,
            snapshot: fixture.prior,
            error: nil,
            sourceLabel: "oauth",
            credits: credits,
            weeklyResetCandidate: fixture.candidate)

        let boundary = try #require(fixture.prior.secondary?.resetsAt)
        func rollover(at offset: TimeInterval) -> UsageSnapshot {
            self.codexWeeklySnapshot(
                email: fixture.first.email,
                weeklyUsedPercent: 0,
                weeklyReset: boundary.addingTimeInterval(7 * 86400),
                updatedAt: boundary.addingTimeInterval(offset),
                dataConfidence: .exact)
        }
        let delayed = fixture.snapshot(0, fixture.now.addingTimeInterval(60))
        // Stacked refresh can reuse delayed evidence. Segmented refresh also has to guard its second read.
        let initial: [SequencedCodexSnapshotLoadStep] = if layout == .stacked {
            [.success(delayed, gated: true)]
        } else {
            [.success(rollover(at: 1)), .success(rollover(at: 2), gated: true)]
        }
        let final = rollover(at: 5)
        let loader = SequencedCodexSnapshotLoader(steps: initial + [
            .success(rollover(at: 3)), .failure("Confirmation unavailable"), .success(rollover(at: 4)), .success(final),
        ])
        let firstHomePath = fixture.firstHome.path
        let siblingUsage = fixture.siblingUsage
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { context in
            guard context.env["CODEX_HOME"] == firstHomePath else { return siblingUsage }
            return try await loader.load()
        }
        let authURL = fixture.firstHome.appendingPathComponent("auth.json")
        let auth = try String(contentsOf: authURL, encoding: .utf8)
        let replacement = auth.replacingOccurrences(of: "\"access-token\"", with: "\"replacement-access-token\"")
        try #require(replacement != auth)
        let gatedCall = initial.count
        let observedAt = layout == .stacked ? delayed.updatedAt : boundary.addingTimeInterval(2)
        await CodexWeeklyResetConfirmation.$observationDateOverride.withValue(observedAt) {
            let refresh = Task { await store.refreshProvider(.codex, allowDisabled: true) }
            if await loader.waitUntilCallCount(gatedCall) {
                #expect(throws: Never.self) { try Data(replacement.utf8).write(to: authURL, options: .atomic) }
            } else {
                Issue.record("The selected account fetch did not reach the credential rotation gate")
            }
            await loader.release(call: gatedCall)
            await refresh.value
        }

        let currentAccount = try #require(store.freshCodexVisibleAccountProjectionForAccountRefresh()
            .visibleAccounts.first { $0.id == fixture.first.id })
        #expect(currentAccount.authFingerprint != fixture.first.authFingerprint)
        #expect(await loader.callCount == gatedCall)
        #expect(store.snapshots[.codex]?.updatedAt == fixture.prior.updatedAt)
        let cached = try #require(snapshotStore.storedSnapshots.first { $0.id == currentAccount.id })
        #expect(cached.snapshot?.secondary?.usedPercent == 5)
        #expect(cached.credits?.remaining == 7)
        #expect(cached.weeklyResetCandidate == nil)
        #expect(store.codexAccountSnapshots.first { $0.id == currentAccount.id }?.weeklyResetCandidate == nil)

        await CodexWeeklyResetConfirmation.$observationDateOverride.withValue(boundary.addingTimeInterval(3)) {
            await store.refreshProvider(.codex, allowDisabled: true)
        }
        #expect(await loader.callCount == gatedCall + 2)
        #expect(store.snapshots[.codex]?.updatedAt == fixture.prior.updatedAt)

        await CodexWeeklyResetConfirmation.$observationDateOverride.withValue(final.updatedAt) {
            await store.refreshProvider(.codex, allowDisabled: true)
        }
        #expect(await loader.callCount == gatedCall + 4)
        #expect(store.snapshots[.codex]?.updatedAt == final.updatedAt)
        #expect(snapshotStore.storedSnapshots.first { $0.id == currentAccount.id }?.snapshot?.updatedAt
            == final.updatedAt)
    }

    @Test(arguments: [MultiAccountMenuLayout.stacked, .segmented])
    func `rejected confirmation preserves usage and credits while live auth is missing`(
        layout: MultiAccountMenuLayout) async throws
    {
        let suite = "CodexWeeklyResetFollowUpTests-missing-live-auth-\(layout)"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = .oauth
        settings.multiAccountMenuLayout = layout
        let home = CodexCredentialFixtures.root.appendingPathComponent("live-home", isDirectory: true)
        let email = "missing-live@example.test"
        try Self.writeCodexAuthFile(homeURL: home, email: email, plan: "Pro", accountId: "missing-live-workspace")
        let removedEmail = "removed-sibling@example.test"
        let siblings = try ["first", "second", "removed"].map { name in
            let siblingHome = CodexCredentialFixtures.root.appendingPathComponent(name, isDirectory: true)
            let siblingEmail = "\(name)-sibling@example.test"
            try Self.writeCodexAuthFile(
                homeURL: siblingHome, email: siblingEmail, plan: "Pro", accountId: "\(name)-workspace")
            return (home: siblingHome, email: siblingEmail)
        }
        let remainingSiblings = siblings.filter { $0.email != removedEmail }
        settings._test_codexFleetProfileDiscovery = .available(siblings.map(\.home.path))
        settings._test_codexReconciliationEnvironment = ["CODEX_HOME": home.path]
        let originalAccounts = settings.codexVisibleAccountProjection.visibleAccounts
        let account = try #require(originalAccounts.first { $0.isLive })
        let removed = try #require(originalAccounts.first { $0.email == removedEmail })
        let authURL = home.appendingPathComponent("auth.json")
        let authData = try Data(contentsOf: authURL)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let prior = self.codexWeeklySnapshot(
            email: email,
            weeklyUsedPercent: 81,
            weeklyReset: now.addingTimeInterval(-60),
            updatedAt: now.addingTimeInterval(-7200),
            dataConfidence: .exact)
        let initial = self.codexWeeklySnapshot(
            email: email,
            weeklyUsedPercent: 0,
            weeklyReset: now.addingTimeInterval(6 * 86400),
            updatedAt: now,
            dataConfidence: .exact)
        let confirmation = self.codexWeeklySnapshot(
            email: email,
            weeklyUsedPercent: 0,
            weeklyReset: initial.secondary?.resetsAt,
            updatedAt: now.addingTimeInterval(1),
            dataConfidence: .exact)
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: now.addingTimeInterval(-4000),
            snapshot: initial,
            credentialBinding: account.weeklyResetCredentialBinding)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: prior.updatedAt)
        let url = CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json")
        let disk = FileCodexAccountUsageSnapshotStore(fileURL: url)
        let removedUsage = self.codexWeeklySnapshot(
            email: removedEmail,
            weeklyUsedPercent: 62,
            weeklyReset: initial.secondary?.resetsAt,
            updatedAt: prior.updatedAt)
        disk.store([.init(account: removed, snapshot: removedUsage, error: nil, sourceLabel: "oauth"), .init(
            account: account,
            snapshot: prior,
            error: nil,
            sourceLabel: "oauth",
            credits: credits,
            weeklyResetCandidate: candidate)])
        let store = self.makeCodexWeeklyPublicationStore(
            settings: settings, suite: suite, snapshotStore: disk, codexHomeOverride: home)
        try #require(store.codexAccountSnapshots.first { $0.id == account.id }?.weeklyResetCandidate != nil)
        let loader = SequencedCodexSnapshotLoader(steps: [.success(initial), .success(confirmation, gated: true)])
        let later = now.addingTimeInterval(60)
        let siblingLoaders = Dictionary(uniqueKeysWithValues: siblings.map { sibling in
            let steps = [now, later].map { date in
                SequencedCodexSnapshotLoadStep.success(self.codexWeeklySnapshot(
                    email: sibling.email,
                    weeklyUsedPercent: 64,
                    weeklyReset: initial.secondary?.resetsAt,
                    updatedAt: date))
            }
            return (sibling.home.path, SequencedCodexSnapshotLoader(steps: layout == .stacked ? steps : [steps[1]]))
        })
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { context in
            let homePath = try #require(context.env["CODEX_HOME"])
            if homePath == home.path { return try await loader.load() }
            let siblingLoader = try #require(siblingLoaders[homePath])
            return try await siblingLoader.load()
        }

        await CodexWeeklyResetConfirmation.$observationDateOverride.withValue(now) {
            let refresh = Task { await store.refreshProvider(.codex, allowDisabled: true) }
            if await loader.waitUntilCallCount(2) {
                #expect(throws: Never.self) { try FileManager.default.removeItem(at: authURL) }
                #expect(store.freshCodexVisibleAccountsForSnapshotHydration().allSatisfy { $0.id != account.id })
            } else {
                Issue.record("The refresh did not start its confirmation read")
            }
            await loader.release(call: 2)
            await refresh.value
        }

        let memory = try #require(store.codexAccountSnapshots.first { $0.id == account.id })
        let restored = try #require(FileCodexAccountUsageSnapshotStore(fileURL: url).load(for: [account]).first)
        for row in [memory, restored] {
            #expect(row.snapshot?.updatedAt == prior.updatedAt)
            #expect(row.snapshot?.secondary?.usedPercent == 81)
            #expect(row.credits?.remaining == 7)
            #expect(row.sourceLabel == "oauth")
            #expect(row.weeklyResetCandidate == nil)
        }

        try #require(disk.load(for: [removed]).count == 1)
        settings._test_codexFleetProfileDiscovery = .available(remainingSiblings.map(\.home.path))
        settings.multiAccountMenuLayout = .stacked
        await CodexWeeklyResetConfirmation.$observationDateOverride.withValue(later) {
            await store.refreshProvider(.codex, allowDisabled: true)
        }
        #expect(await loader.callCount == 2)
        #expect(store.codexAccountSnapshots.map(\.account.email).sorted() == remainingSiblings.map(\.email).sorted())
        #expect(store.codexAccountSnapshots.allSatisfy { $0.snapshot?.updatedAt == later })
        #expect(disk.load(for: [removed]).isEmpty)

        try authData.write(to: authURL, options: .atomic)
        let accounts = store.freshCodexVisibleAccountsForSnapshotHydration()
        try #require(accounts.contains { $0.id == account.id })
        let saved = FileCodexAccountUsageSnapshotStore(fileURL: url).load(for: accounts)
        #expect(saved.count == 3)
        let returned = try #require(saved.first { $0.id == account.id })
        #expect(returned.snapshot?.updatedAt == prior.updatedAt)
        #expect(returned.snapshot?.secondary?.usedPercent == 81)
        #expect(returned.credits?.remaining == 7)
        #expect(returned.sourceLabel == "oauth")
        #expect(returned.weeklyResetCandidate == nil)
    }

    @Test
    func `credits-only row survives confirmation recovery and a disk-only stacked refresh`() async throws {
        let suite = "CodexWeeklyResetFollowUpTests-credits-only-confirmation"
        let fixture = try self.makeFleetAliasFollowUpFixture(suite: suite, sharedSeat: false)
        fixture.settings.multiAccountMenuLayout = .stacked
        let account = fixture.first
        let homePath = fixture.firstHome.path
        let authURL = fixture.firstHome.appendingPathComponent("auth.json")
        let auth = try Data(contentsOf: authURL)
        let limit = CodexCreditLimitSnapshot(
            used: 27, limit: 1000, remainingPercent: 97.3, resetsAt: nil, updatedAt: fixture.now)
        let credits = CreditsSnapshot(remaining: 0, events: [], updatedAt: fixture.now, codexCreditLimit: limit)
        let disk = FileCodexAccountUsageSnapshotStore(
            fileURL: CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json"))
        disk.store([.init(account: account, snapshot: nil, error: nil, sourceLabel: "oauth", credits: credits)])
        let store = self.makeCodexWeeklyPublicationStore(settings: fixture.settings, suite: suite, snapshotStore: disk)
        try #require(store.codexAccountSnapshots.first { $0.id == account.id }?.credits == credits)

        let loader = SequencedCodexSnapshotLoader(steps: [
            .success(fixture.snapshot(0, fixture.now)),
            .success(fixture.snapshot(0, fixture.now.addingTimeInterval(1)), gated: true),
        ])
        let siblingUsage = fixture.siblingUsage
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { context in
            if context.env["CODEX_HOME"] == homePath { return try await loader.load() }
            return siblingUsage
        }

        await CodexWeeklyResetConfirmation.$observationDateOverride.withValue(fixture.now) {
            let refresh = Task { await store.refreshProvider(.codex, allowDisabled: true) }
            if await loader.waitUntilCallCount(2) {
                #expect(throws: Never.self) { try FileManager.default.removeItem(at: authURL) }
                #expect(store.freshCodexVisibleAccountsForSnapshotHydration().allSatisfy { $0.id != account.id })
            } else {
                Issue.record("The refresh did not start its confirmation read")
            }
            await loader.release(call: 2)
            await refresh.value
        }

        let recovered = store.codexAccountSnapshots.first { $0.id == account.id }
        for row in [recovered, disk.load(for: [account]).first] {
            #expect(row?.snapshot == nil)
            #expect(row?.credits == credits)
            #expect(row?.sourceLabel == "oauth")
            #expect(row?.weeklyResetCandidate == nil)
        }

        try auth.write(to: authURL, options: .atomic)
        fixture.settings.codexActiveSource = fixture.second.selectionSource
        store.codexAccountSnapshots.removeAll { $0.id == account.id }
        let refreshed = fixture.snapshot(45, fixture.now.addingTimeInterval(60))
        let refreshWithFailedLimit = TestCodexFetchStrategy(
            loader: { refreshed },
            kind: .oauth,
            sourceLabel: "oauth",
            monthlyLimitEnrichmentFailed: true)
        let base = try #require(store.providerSpecs[.codex])
        store.providerSpecs[.codex] = Self.makeCodexProviderSpec(baseSpec: base) { context in
            if context.env["CODEX_HOME"] == homePath {
                return [refreshWithFailedLimit]
            }
            return [TestCodexFetchStrategy(loader: { siblingUsage })]
        }

        await store.refreshProvider(.codex, allowDisabled: true)

        let memory = store.codexAccountSnapshots.first { $0.id == account.id }
        for row in [memory, disk.load(for: [account]).first] {
            #expect(row?.snapshot?.updatedAt == refreshed.updatedAt)
            #expect(row?.credits == credits)
        }
    }

    @Test(arguments: [CodexUsageDataSource.oauth, .cli], [false, true])
    func `stacked refresh preserves a managed account when its auth is missing at the start`(
        source: CodexUsageDataSource,
        diskOnly: Bool) async throws
    {
        let suite = "CodexWeeklyResetFollowUpTests-missing-managed-auth-\(source)-\(diskOnly)"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = source
        settings.multiAccountMenuLayout = .stacked
        let accounts = try ["active", "missing"].map { name in
            try self.makeManagedCodexWeeklyPublicationAccount(
                id: UUID(),
                email: "\(name)@example.test",
                workspaceID: "\(name)-workspace",
                workspaceLabel: name,
                homeURL: CodexCredentialFixtures.root.appendingPathComponent(name, isDirectory: true))
        }
        let managedURL = try self.makeManagedAccountStoreURL(accounts: accounts)
        settings._test_managedCodexAccountStoreURL = managedURL
        settings.codexActiveSource = .managedAccount(id: accounts[0].id)
        let initialAccounts = settings.codexVisibleAccountProjection.visibleAccounts
        let missing = try #require(initialAccounts.first { !$0.isActive })
        let active = try #require(initialAccounts.first { $0.isActive })
        let missingHome = accounts[1].managedHomePath
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let prior = self.codexWeeklySnapshot(
            email: missing.email, weeklyUsedPercent: 82, weeklyReset: now.addingTimeInterval(86400), updatedAt: now)
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: now, snapshot: prior, credentialBinding: missing.weeklyResetCredentialBinding)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: now)
        let sourceLabel = source == .cli ? "codex-cli" : "oauth"
        let cliError = RPCWireError.requestFailed("Codex account authentication required to read rate limits")
        let disk = FileCodexAccountUsageSnapshotStore(
            fileURL: CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json"))
        disk.store([.init(
            account: missing,
            snapshot: prior,
            error: nil,
            sourceLabel: sourceLabel,
            credits: credits,
            weeklyResetCandidate: candidate)])
        let store = self.makeCodexWeeklyPublicationStore(settings: settings, suite: suite, snapshotStore: disk)
        try #require(store.codexAccountSnapshots.first?.weeklyResetCandidate != nil)
        if diskOnly { store.codexAccountSnapshots = [] }
        let authURL = CodexAuthFingerprint.authFileURL(homePath: missingHome)
        let originalAuth = try String(contentsOf: authURL, encoding: .utf8)
        try FileManager.default.removeItem(at: authURL)
        let refreshedAccount = try #require(store.freshCodexVisibleAccountsForSnapshotHydration().first {
            $0.id == missing.id
        })
        #expect(refreshedAccount.authFingerprint == missing.authFingerprint)
        #expect(refreshedAccount.workspaceAccountID == missing.workspaceAccountID)
        let activeUsage = self.codexWeeklySnapshot(
            email: active.email, weeklyUsedPercent: 45, weeklyReset: now.addingTimeInterval(86400), updatedAt: now)
        let base = try #require(store.providerSpecs[.codex])
        store.providerSpecs[.codex] = Self.makeCodexProviderSpec(baseSpec: base) { context in
            guard context.env["CODEX_HOME"] == missingHome else {
                return [TestCodexFetchStrategy(loader: { activeUsage })]
            }
            if source == .cli {
                return [TestCodexFetchStrategy(loader: { throw cliError }, id: "codex.cli", sourceLabel: sourceLabel)]
            }
            return [CodexOAuthFetchStrategy()]
        }
        let transport = ProviderHTTPTransportStub { _ in
            Issue.record("The missing credential must not reach the network")
            throw URLError(.cancelled)
        }

        await CodexAuthenticatedHTTPTransport.$overrideForTesting.withValue(transport) {
            await store.refreshProvider(.codex, allowDisabled: true)
        }

        let memory = try #require(store.codexAccountSnapshots.first { $0.id == missing.id })
        let persisted = try #require(disk.load(for: [missing]).first)
        let error = source == .cli ? cliError.localizedDescription
            : ProviderFetchError.noAvailableStrategy(.codex).localizedDescription
        for row in [memory, persisted] {
            #expect(row.snapshot?.secondary?.usedPercent == 82)
            #expect(row.credits?.remaining == 7)
            #expect(row.sourceLabel == sourceLabel)
            #expect(row.error == error)
            #expect(row.weeklyResetCandidate == nil)
        }
        #expect(store.snapshots[.codex]?.secondary?.usedPercent == 45)

        if source == .oauth {
            let rotatedAuth = originalAuth.replacingOccurrences(of: "\"access-token\"", with: "\"rotated-token\"")
            try #require(rotatedAuth != originalAuth)
            try Data(rotatedAuth.utf8).write(to: authURL, options: .atomic)
            let projection = store.freshCodexVisibleAccountProjectionForAccountRefresh()
            let rotated = try #require(projection.visibleAccounts.first { $0.id == missing.id })
            try #require(rotated.authFingerprint != missing.authFingerprint)
            let restored = [
                disk.load(for: [rotated]).first,
                UsageStore.codexAccountSnapshots([memory], reconciledWith: projection).first,
                store.prunedCodexAccountSnapshots(for: projection).first { $0.id == rotated.id },
            ]
            for restoredRow in restored {
                let row = try #require(restoredRow)
                #expect(row.account == rotated)
                #expect(row.snapshot?.secondary?.usedPercent == 82)
                #expect(row.credits?.remaining == 7)
                #expect(row.sourceLabel == "oauth")
                #expect(row.error == nil)
                #expect(row.weeklyResetCandidate == nil)
            }
        }
    }

    @Test(arguments: [false, true])
    func `credits persistence keeps a sibling omitted by a stacked refresh`(restoreAuth: Bool) async throws {
        let suite = "CodexWeeklyResetFollowUpTests-credits-retention"
        let fixture = try self.makeFleetAliasFollowUpFixture(suite: suite, sharedSeat: false)
        let settings = fixture.settings
        settings.multiAccountMenuLayout = .stacked
        let missingHome = CodexCredentialFixtures.root.appendingPathComponent("missing-sibling", isDirectory: true)
        let email = "sibling@example.test"
        try Self.writeCodexAuthFile(homeURL: missingHome, email: email, plan: "Pro", accountId: "sibling-workspace")
        settings._test_codexFleetProfileDiscovery = .available([
            fixture.firstHome.path, fixture.secondHome.path, missingHome.path,
        ])
        let missing = try #require(settings.codexVisibleAccountProjection.visibleAccounts.first { $0.email == email })
        let prior = self.codexWeeklySnapshot(
            email: email, weeklyUsedPercent: 67, weeklyReset: fixture.prior.secondary?.resetsAt, updatedAt: fixture.now)
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: fixture.now, snapshot: prior, credentialBinding: missing.weeklyResetCredentialBinding)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: prior.updatedAt)
        let disk = FileCodexAccountUsageSnapshotStore(
            fileURL: CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json"))
        disk.store([.init(
            account: missing,
            snapshot: prior,
            error: "Previous refresh failed",
            sourceLabel: "oauth",
            credits: credits,
            weeklyResetCandidate: candidate)])
        let store = self.makeCodexWeeklyPublicationStore(settings: settings, suite: suite, snapshotStore: disk)
        let authURL = missingHome.appendingPathComponent("auth.json")
        let auth = try Data(contentsOf: authURL)
        try FileManager.default.removeItem(at: authURL)
        let firstUsage = fixture.snapshot(48, fixture.now)
        let siblingUsage = fixture.siblingUsage
        let firstHomePath = fixture.firstHome.path
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { context in
            context.env["CODEX_HOME"] == firstHomePath ? firstUsage : siblingUsage
        }
        await store.refreshProvider(.codex, allowDisabled: true)
        try #require(!store.codexAccountSnapshots.contains { $0.id == missing.id })
        let retained = try #require(disk.load(for: [missing]).first)
        #expect(retained.error == nil)
        #expect(retained.weeklyResetCandidate == nil)
        if restoreAuth {
            try auth.write(to: authURL, options: .atomic)
            let returned = try #require(store.freshCodexVisibleAccountsForSnapshotHydration().first {
                $0.id == missing.id
            })
            #expect(returned.authFingerprint == missing.authFingerprint)
        }

        let active = try #require(store.codexAccountSnapshots.first { $0.account.isActive })
        store.lastCreditsSnapshotOwnerGuard = UsageStore.codexScopedRefreshGuard(for: active.account)
        store.credits = CreditsSnapshot(remaining: 12, events: [], updatedAt: fixture.now)
        store.persistPublishedCodexCreditsIntoAccountSnapshotsIfNeeded()

        #expect(disk.load(for: [active.account]).first?.credits?.remaining == 12)
        let persisted = try #require(disk.load(for: [missing]).first)
        #expect(persisted.snapshot?.secondary?.usedPercent == 67)
        #expect(persisted.credits?.remaining == 7)
        #expect(persisted.sourceLabel == "oauth")
        #expect(persisted.error == nil)
        #expect(persisted.weeklyResetCandidate == nil)
    }

    @Test
    func `a partial credits write preserves a credits-only sibling across credential changes`() throws {
        let suite = "CodexWeeklyResetFollowUpTests-credits-only-retention"
        let fixture = try self.makeFleetAliasFollowUpFixture(suite: suite, sharedSeat: false)
        fixture.settings.multiAccountMenuLayout = .stacked
        let sibling = fixture.second
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: fixture.now)
        let cached = CodexAccountUsageSnapshot(
            account: sibling,
            snapshot: nil,
            error: "Previous refresh failed",
            sourceLabel: "oauth",
            credits: credits,
            weeklyResetCandidate: CodexWeeklyResetPublicationCandidate(
                firstObservedAt: fixture.now,
                snapshot: fixture.siblingUsage,
                credentialBinding: sibling.weeklyResetCredentialBinding))
        try #require(cached.weeklyResetCandidate != nil)
        let disk = FileCodexAccountUsageSnapshotStore(
            fileURL: CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json"))
        disk.store([cached])
        let store = self.makeCodexWeeklyPublicationStore(settings: fixture.settings, suite: suite, snapshotStore: disk)

        let authURL = fixture.secondHome.appendingPathComponent("auth.json")
        let auth = try String(contentsOf: authURL, encoding: .utf8)
        try FileManager.default.removeItem(at: authURL)
        store.codexAccountSnapshots = fixture.store.codexAccountSnapshots.filter { $0.id == fixture.first.id }
        store.lastCreditsSnapshotOwnerGuard = UsageStore.codexScopedRefreshGuard(for: fixture.first)
        store.credits = CreditsSnapshot(remaining: 12, events: [], updatedAt: fixture.now)
        store.persistPublishedCodexCreditsIntoAccountSnapshotsIfNeeded()
        #expect(disk.load(for: [fixture.first]).first?.credits?.remaining == 12)

        try Data(auth.utf8).write(to: authURL, options: .atomic)
        let returned = try #require(store.freshCodexVisibleAccountsForSnapshotHydration().first { $0.id == sibling.id })
        #expect(returned.authFingerprint == sibling.authFingerprint)
        let restored = try #require(disk.load(for: [returned]).first)

        // Restore the stale metadata so the rotation paths handle it directly.
        disk.store([cached])
        store.codexAccountSnapshots = [cached]
        let rotatedAuth = auth.replacingOccurrences(of: "\"access-token\"", with: "\"rotated-token\"")
        try Data(rotatedAuth.utf8).write(to: authURL, options: .atomic)
        let projection = store.freshCodexVisibleAccountProjectionForAccountRefresh()
        let rotated = try #require(projection.visibleAccounts.first { $0.id == sibling.id })
        try #require(rotated.authFingerprint != sibling.authFingerprint)
        let reloaded = try #require(disk.load(for: [rotated]).first)
        let reconciled = try #require(UsageStore.codexAccountSnapshots([cached], reconciledWith: projection).first)
        let pruned = try #require(store.prunedCodexAccountSnapshots(for: projection).first)
        for row in [restored, reloaded, reconciled, pruned] {
            #expect(row.snapshot == nil)
            #expect(row.credits == credits)
            #expect(row.error == nil)
            #expect(row.weeklyResetCandidate == nil)
        }
    }

    @Test(arguments: [MultiAccountMenuLayout.stacked, .segmented])
    func `confirmation read under a temporary credential cannot publish after it reverts`(
        layout: MultiAccountMenuLayout) async throws
    {
        let suite = "CodexWeeklyResetFollowUpTests-confirmation-credential-revert-\(layout)"
        let fixture = try self.makeFleetAliasFollowUpFixture(suite: suite, sharedSeat: false)
        fixture.settings.multiAccountMenuLayout = layout
        let authURL = fixture.firstHome.appendingPathComponent("auth.json")
        var auth = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: authURL)) as? [String: Any])
        auth["last_refresh"] = ISO8601DateFormatter().string(from: Date())
        let original = try JSONSerialization.data(withJSONObject: auth, options: .sortedKeys)
        let originalText = try #require(String(data: original, encoding: .utf8))
        let replacement = Data(originalText
            .replacingOccurrences(of: "\"access-token\"", with: "\"temporary-token\"").utf8)
        try #require(original != replacement)
        try original.write(to: authURL, options: .atomic)
        let selected = try #require(fixture.store.freshCodexVisibleAccountsForSnapshotHydration()
            .first { $0.id == fixture.first.id })
        let now = Date()
        let prior = self.codexWeeklySnapshot(
            email: selected.email,
            weeklyUsedPercent: 81,
            weeklyReset: now.addingTimeInterval(-60),
            updatedAt: now.addingTimeInterval(-600),
            dataConfidence: .exact)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: prior.updatedAt)
        let url = CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json")
        let disk = FileCodexAccountUsageSnapshotStore(fileURL: url)
        disk.store([.init(account: selected, snapshot: prior, error: nil, sourceLabel: "oauth", credits: credits)])
        let store = self.makeCodexWeeklyPublicationStore(settings: fixture.settings, suite: suite, snapshotStore: disk)
        let beforeLoad = TestConditionSignal()
        let loadAllowed = TestConditionSignal()
        let requestStarted = TestConditionSignal()
        let returnAllowed = TestConditionSignal()
        let fetches = OSAllocatedUnfairLock(initialState: 0)
        let targetHome = fixture.firstHome.path
        let siblingUsage = fixture.siblingUsage
        let base = try #require(store.providerSpecs[.codex])
        store.providerSpecs[.codex] = Self.makeCodexProviderSpec(baseSpec: base) { context in
            guard context.env["CODEX_HOME"] == targetHome else {
                return [TestCodexFetchStrategy(loader: { siblingUsage })]
            }
            let read = fetches.withLock { count in
                count += 1
                return count
            }
            if read == 2 {
                beforeLoad.signal()
                guard await loadAllowed.wait() else { return [] }
            }
            return [CodexOAuthFetchStrategy()]
        }
        let boundary = Int(now.addingTimeInterval(6 * 86400).timeIntervalSince1970)
        let transport = ProviderHTTPTransportStub { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            if url.path.hasSuffix("/rate-limit-reset-credits") {
                return (Data(#"{"credits":[]}"#.utf8), response)
            }
            try #require(url.path.hasSuffix("/usage"))
            if fetches.withLock({ $0 }) == 2 {
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer temporary-token")
                requestStarted.signal()
                try #require(await returnAllowed.wait())
            } else {
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-token")
            }
            let body = """
            {"plan_type":"pro","rate_limit":{"secondary_window":
              {"used_percent":0,"reset_at":\(boundary),"limit_window_seconds":604800}}}
            """
            return (Data(body.utf8), response)
        }

        await CodexAuthenticatedHTTPTransport.$overrideForTesting.withValue(transport) {
            let refresh = Task { await store.refreshProvider(.codex, allowDisabled: true) }
            if await beforeLoad.wait() {
                #expect(store.freshCodexAccountScopedRefreshGuard().authFingerprint == selected.authFingerprint)
                #expect(throws: Never.self) { try replacement.write(to: authURL, options: .atomic) }
                loadAllowed.signal()
                if await requestStarted.wait() {
                    #expect(throws: Never.self) { try original.write(to: authURL, options: .atomic) }
                    #expect(store.freshCodexAccountScopedRefreshGuard().authFingerprint == selected.authFingerprint)
                } else {
                    Issue.record("The confirmation did not send a request under the temporary fixture credential")
                }
            } else {
                Issue.record("The first usage result did not request confirmation")
            }
            loadAllowed.signal()
            returnAllowed.signal()
            await refresh.value
        }

        #expect(fetches.withLock { $0 } == 2)
        #expect(store.snapshots[.codex]?.updatedAt == prior.updatedAt)
        let memory = try #require(store.codexAccountSnapshots.first { $0.id == selected.id })
        let restored = try #require(FileCodexAccountUsageSnapshotStore(fileURL: url).load(for: [selected]).first)
        for row in [memory, restored] {
            #expect(row.snapshot?.secondary?.usedPercent == 81)
            #expect(row.credits?.remaining == 7)
            #expect(row.weeklyResetCandidate == nil)
        }
    }

    @Test(arguments: [false, true])
    func `first refresh hydrates restored managed usage after native credential rotation`(
        rotateAfterRestore: Bool) async throws
    {
        let suite = "CodexWeeklyResetFollowUpTests-managed-rotation-startup"
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = .oauth
        let home = CodexCredentialFixtures.root.appendingPathComponent("managed-home", isDirectory: true)
        let account = try self.makeManagedCodexWeeklyPublicationAccount(
            id: UUID(),
            email: "managed-rotation@example.test",
            workspaceID: "managed-rotation-workspace",
            workspaceLabel: "Managed fixture",
            homeURL: home)
        let managedURL = try self.makeManagedAccountStoreURL(accounts: [account])
        defer { try? FileManager.default.removeItem(at: managedURL) }
        settings._test_managedCodexAccountStoreURL = managedURL
        settings.codexActiveSource = .managedAccount(id: account.id)
        let original = try #require(settings.codexVisibleAccountProjection.visibleAccounts.first { $0.isActive })
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let boundary = now.addingTimeInterval(86400)
        let prior = self.codexWeeklySnapshot(
            email: original.email, weeklyUsedPercent: 81, weeklyReset: boundary, updatedAt: now)
        let candidate = CodexWeeklyResetPublicationCandidate(
            firstObservedAt: now, snapshot: prior, credentialBinding: original.weeklyResetCredentialBinding)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: now)
        let disk = FileCodexAccountUsageSnapshotStore(
            fileURL: CodexCredentialFixtures.root.appendingPathComponent("cached-usage.json"))
        disk.store([.init(
            account: original,
            snapshot: prior,
            error: nil,
            sourceLabel: "oauth",
            credits: credits,
            weeklyResetCandidate: candidate)])

        let authURL = home.appendingPathComponent("auth.json")
        let auth = try String(contentsOf: authURL, encoding: .utf8)
        let replacement = auth.replacingOccurrences(of: "\"access-token\"", with: "\"rotated-token\"")
        try #require(replacement != auth)
        if !rotateAfterRestore {
            try Data(replacement.utf8).write(to: authURL, options: .atomic)
        }
        let store = self.makeCodexWeeklyPublicationStore(settings: settings, suite: suite, snapshotStore: disk)
        let restored = try #require(store.codexAccountSnapshots.first)
        #expect((restored.account.authFingerprint == original.authFingerprint) == rotateAfterRestore)
        #expect(settings.codexVisibleAccountProjection.visibleAccounts.first { $0.isActive }?.authFingerprint
            == original.authFingerprint)
        #expect(restored.snapshot?.updatedAt == now)
        #expect((restored.weeklyResetCandidate != nil) == rotateAfterRestore)
        if rotateAfterRestore {
            try Data(replacement.utf8).write(to: authURL, options: .atomic)
        }

        let loader = SequencedCodexSnapshotLoader(steps: [.failure("Fixture fetch unavailable", gated: true)])
        self.installContextualCodexProvider(on: store, sourceLabel: "oauth", kind: .oauth) { _ in
            try await loader.load()
        }
        let refresh = Task { await store.refreshProvider(.codex, allowDisabled: true) }
        #expect(await loader.waitUntilCallCount(1))
        #expect(store.snapshots[.codex]?.updatedAt == now)
        #expect(store.credits?.remaining == 7)
        #expect(store.lastSourceLabels[.codex] == "oauth")
        #expect(store.codexAccountSnapshots.first?.snapshot?.secondary?.usedPercent == 81)
        #expect(store.codexAccountSnapshots.first?.account.authFingerprint ==
            CodexAuthFingerprint.fingerprint(homePath: home.path))
        #expect(store.codexAccountSnapshots.first?.weeklyResetCandidate == nil)
        await loader.release(call: 1)
        await refresh.value
    }

    @Test
    func `legacy evidence is dropped even when the cache row already names the replacement credential`() throws {
        let fixture = try self.makeFleetAliasFollowUpFixture(
            suite: "CodexWeeklyResetFollowUpTests-v1-upgrade", sharedSeat: false)
        let authURL = fixture.firstHome.appendingPathComponent("auth.json")
        let auth = try String(contentsOf: authURL, encoding: .utf8)
        let replacement = auth.replacingOccurrences(of: "\"access-token\"", with: "\"replacement-access-token\"")
        try Data(replacement.utf8).write(to: authURL, options: .atomic)
        let current = try #require(fixture.store.freshCodexVisibleAccountProjectionForAccountRefresh()
            .visibleAccounts.first { $0.id == fixture.first.id })
        try #require(current.authFingerprint != fixture.first.authFingerprint)
        let credits = CreditsSnapshot(remaining: 7, events: [], updatedAt: fixture.prior.updatedAt)
        let url = TestFixtureScratch.root.appendingPathComponent("reset-v1-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = FileCodexAccountUsageSnapshotStore(fileURL: url)
        writer.store([CodexAccountUsageSnapshot(
            account: current, snapshot: fixture.prior, error: nil, sourceLabel: "oauth", credits: credits)])
        var payload = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var records = try #require(payload["records"] as? [[String: Any]])
        records[0]["weeklyResetCandidate"] = try [
            "evidenceVersion": 1,
            "firstObservedAt": fixture.candidate.firstObservedAt.timeIntervalSinceReferenceDate,
            "createdAt": fixture.candidate.createdAt.timeIntervalSinceReferenceDate,
            "snapshot": JSONSerialization.jsonObject(with: JSONEncoder().encode(fixture.candidate.snapshot)),
        ]
        payload["records"] = records
        try JSONSerialization.data(withJSONObject: payload).write(to: url, options: .atomic)

        let restored = try #require(FileCodexAccountUsageSnapshotStore(fileURL: url).load(for: [current]).first)
        #expect(restored.snapshot?.updatedAt == fixture.prior.updatedAt)
        #expect(restored.snapshot?.secondary?.usedPercent == 5)
        #expect(restored.credits?.remaining == 7)
        #expect(restored.sourceLabel == "oauth")
        #expect(restored.weeklyResetCandidate == nil)
    }
}

// MARK: - Fleet alias fixture

@MainActor
extension CodexAccountScopedRefreshTests {
    struct FleetAliasFollowUpFixture {
        let settings: SettingsStore
        let store: UsageStore
        let first: CodexVisibleAccount
        let second: CodexVisibleAccount
        let firstHome: URL
        let secondHome: URL
        let now: Date
        let clock: OSAllocatedUnfairLock<Date>
        let prior: UsageSnapshot
        let siblingUsage: UsageSnapshot
        let candidate: CodexWeeklyResetPublicationCandidate
        let snapshot: @Sendable (Double, Date) -> UsageSnapshot
    }

    func makeFleetAliasFollowUpFixture(suite: String, sharedSeat: Bool) throws -> FleetAliasFollowUpFixture {
        let settings = self.makeSettingsStore(suite: suite)
        settings.refreshFrequency = .manual
        settings.codexCookieSource = .off
        settings.codexUsageDataSource = .oauth
        settings.multiAccountMenuLayout = .segmented
        let root = CodexCredentialFixtures.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let firstHome = root.appendingPathComponent("malcolm", isDirectory: true)
        let secondHome = root.appendingPathComponent("jace", isDirectory: true)
        let firstEmail = sharedSeat ? "shared-seat@example.test" : "malcolm-seat@example.test"
        let secondEmail = sharedSeat ? firstEmail : "jace-seat@example.test"
        try Self.writeCodexAuthFile(
            homeURL: firstHome,
            email: firstEmail,
            plan: "Pro",
            accountId: sharedSeat ? "shared-workspace" : "malcolm-workspace")
        try Self.writeCodexAuthFile(
            homeURL: secondHome,
            email: secondEmail,
            plan: "Pro",
            accountId: sharedSeat ? "shared-workspace" : "jace-workspace")
        settings._test_codexFleetProfileDiscovery = .available([firstHome.path, secondHome.path])
        settings.codexActiveSource = .profileHome(path: firstHome.path)
        let accounts = settings.codexVisibleAccountProjection.visibleAccounts
        let first = try #require(accounts.first { $0.selectionSource == .profileHome(path: firstHome.path) })
        let second = try #require(accounts.first { $0.selectionSource == .profileHome(path: secondHome.path) })
        #expect(first.id != second.id)

        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let boundary = now.addingTimeInterval(7 * 24 * 60 * 60)
        let accountSnapshot: @Sendable (String, Double, Date) -> UsageSnapshot = { email, used, date in
            UsageSnapshot(
                primary: RateWindow(
                    usedPercent: 0,
                    windowMinutes: 300,
                    resetsAt: date.addingTimeInterval(4 * 3600),
                    resetDescription: nil),
                secondary: RateWindow(
                    usedPercent: used, windowMinutes: 10080, resetsAt: boundary, resetDescription: nil),
                codexResetCredits: Self.followUpResetCredits(at: date, capturedAt: now, boundary: boundary),
                updatedAt: date,
                identity: ProviderIdentitySnapshot(
                    providerID: .codex, accountEmail: email, accountOrganization: nil, loginMethod: "Pro"),
                dataConfidence: .exact)
        }
        let snapshot: @Sendable (Double, Date) -> UsageSnapshot = { accountSnapshot(firstEmail, $0, $1) }
        let prior = snapshot(5, now.addingTimeInterval(-2 * 24 * 60 * 60))
        let siblingUsage = accountSnapshot(secondEmail, 42, now.addingTimeInterval(-2))
        let snapshotStore = RecordingCodexAccountUsageSnapshotStore(initialSnapshots: [
            .init(account: first, snapshot: prior, error: nil, sourceLabel: "oauth"),
            .init(account: second, snapshot: siblingUsage, error: nil, sourceLabel: "oauth"),
        ])
        let store = self.makeCodexWeeklyPublicationStore(
            settings: settings, suite: suite, snapshotStore: snapshotStore)
        #expect(store.codexAccountSnapshots.count == 2)
        return FleetAliasFollowUpFixture(
            settings: settings,
            store: store,
            first: first,
            second: second,
            firstHome: firstHome,
            secondHome: secondHome,
            now: now,
            clock: OSAllocatedUnfairLock(initialState: now),
            prior: prior,
            siblingUsage: siblingUsage,
            candidate: CodexWeeklyResetPublicationCandidate(
                firstObservedAt: now,
                snapshot: snapshot(0, now),
                credentialBinding: first.weeklyResetCredentialBinding),
            snapshot: snapshot)
    }

    func codexFleetForecast(settings: SettingsStore, store: UsageStore) -> JonesAccountAggregate? {
        let projection = settings.codexVisibleAccountProjection
        let display = CodexAccountMenuDisplay(
            accounts: projection.visibleAccounts,
            snapshots: store.codexAccountSnapshots,
            activeVisibleAccountID: projection.activeVisibleAccountID,
            layout: .stacked)
        return JonesAccountAggregate.codex(
            projection: projection,
            accounts: StatusItemController.projectedCodexAccounts(display: display),
            now: Date(timeIntervalSince1970: 2_000_000_000))
    }

    nonisolated static func followUpResetCredits(
        at date: Date,
        capturedAt now: Date,
        boundary: Date) -> CodexRateLimitResetCreditsSnapshot
    {
        CodexRateLimitResetCreditsSnapshot(
            credits: [CodexRateLimitResetCredit(
                id: "available-credit",
                resetType: "codex_rate_limits",
                status: .available,
                grantedAt: now.addingTimeInterval(-3 * 86400),
                expiresAt: boundary.addingTimeInterval(86400),
                redeemStartedAt: nil,
                redeemedAt: nil,
                title: nil,
                description: nil)],
            availableCount: 1,
            updatedAt: date)
    }
}

enum CodexWeeklyFollowUpStop: CaseIterable, Sendable {
    case credentials, cli, pat, disabled, expired
}

enum ExternalOAuthConfirmationCase: CaseIterable, Sendable {
    case matching, rotated, nativeSelected
}

private actor CodexWeeklyFollowUpGate {
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var waitCount = 0

    func wait() async {
        self.waitCount += 1
        if self.released { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() } else { self.continuation = continuation }
            }
        } onCancel: {
            Task { await self.resume() }
        }
    }

    func resume() {
        self.released = true
        self.continuation?.resume()
        self.continuation = nil
    }
}
