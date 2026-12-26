import CodexBarCore
import Foundation
import os.lock
import Testing
@testable import CodexBar

@MainActor
extension CodexAccountScopedRefreshTests {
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
        settings._test_liveSystemCodexAccount = self.liveAccount(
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
