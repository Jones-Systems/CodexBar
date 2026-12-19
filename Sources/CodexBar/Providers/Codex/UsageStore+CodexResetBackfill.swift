import CodexBarCore
import Foundation

/// Reset-time backfill for Codex rate windows: rebuilds raw snapshot slots from cached lane data so
/// missing reset timestamps survive refreshes without disturbing fresh quota values.
extension UsageStore {
    /// A verified subscription change for the same Codex account starts a new quota baseline.
    ///
    /// Both snapshots must report a known plan and identify the same account (matching account IDs
    /// when both carry one, otherwise matching normalized emails). Unknown plans or identities, and
    /// snapshots from different accounts, are not plan changes: account transitions keep their own
    /// owner guards, and another account's evidence is never invalidated by this account's plan.
    nonisolated static func codexPlanChanged(from previous: UsageSnapshot?, to current: UsageSnapshot) -> Bool {
        guard let previous,
              let previousPlan = CodexWeeklyResetConfirmation.normalizedPlan(previous),
              let currentPlan = CodexWeeklyResetConfirmation.normalizedPlan(current),
              previousPlan != currentPlan
        else { return false }
        return self.codexSnapshotsShareAccount(previous, current)
    }

    private nonisolated static func codexSnapshotsShareAccount(_ lhs: UsageSnapshot, _ rhs: UsageSnapshot) -> Bool {
        let lhsIdentity = lhs.identity(for: .codex)
        let rhsIdentity = rhs.identity(for: .codex)
        let lhsAccountID = lhsIdentity?.accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rhsAccountID = rhsIdentity?.accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let lhsAccountID, let rhsAccountID, !lhsAccountID.isEmpty, !rhsAccountID.isEmpty {
            return lhsAccountID == rhsAccountID
        }
        guard let lhsEmail = CodexIdentityResolver.normalizeEmail(lhs.accountEmail(for: .codex)),
              let rhsEmail = CodexIdentityResolver.normalizeEmail(rhs.accountEmail(for: .codex))
        else { return false }
        return lhsEmail == rhsEmail
    }

    /// Reset backfill source for a fresh Codex snapshot, dropped after a verified plan change.
    nonisolated static func codexResetBackfillSource(
        _ cached: UsageSnapshot?,
        for current: UsageSnapshot) -> UsageSnapshot?
    {
        self.codexPlanChanged(from: cached, to: current) ? nil : cached
    }

    /// The owner-matched cached reset snapshot for a fresh Codex result, unless its plan changed.
    func codexResetBackfillSource(
        matching guardValue: CodexAccountScopedRefreshGuard?,
        current: UsageSnapshot) -> UsageSnapshot?
    {
        Self.codexResetBackfillSource(self.codexLastKnownResetSnapshot(matching: guardValue), for: current)
    }

    /// Merged reset backfill from one account's cached snapshots, excluding previous-plan evidence.
    nonisolated static func codexMergedResetBackfillSnapshot(
        _ snapshots: [UsageSnapshot],
        samePlanAs current: UsageSnapshot) -> UsageSnapshot?
    {
        self.codexMergedResetBackfillSnapshot(snapshots.filter { !self.codexPlanChanged(from: $0, to: current) })
    }

    nonisolated static func codexBackfillingResetWindows(
        _ snapshot: UsageSnapshot,
        from cached: UsageSnapshot) -> UsageSnapshot
    {
        guard !self.codexPlanChanged(from: cached, to: snapshot) else { return snapshot }
        let primary = self.codexBackfilledSlotWindow(
            slotWindow: snapshot.primary,
            lane: .session,
            snapshot: snapshot,
            cached: cached)
        let secondary = self.codexBackfilledSlotWindow(
            slotWindow: snapshot.secondary,
            lane: .weekly,
            snapshot: snapshot,
            cached: cached)
        guard primary != snapshot.primary || secondary != snapshot.secondary else { return snapshot }
        return snapshot.with(primary: primary, secondary: secondary)
    }

    /// Rebuilds one raw snapshot slot during reset backfill. Monthly-classified windows live outside
    /// the session/weekly lane lookup, so a fresh 30-day window must be preserved in place (with its
    /// own reset backfill) instead of being dropped or overwritten by a stale cached lane window.
    private nonisolated static func codexBackfilledSlotWindow(
        slotWindow: RateWindow?,
        lane: CodexConsumerProjection.RateLane,
        snapshot: UsageSnapshot,
        cached: UsageSnapshot) -> RateWindow?
    {
        if let slotWindow, slotWindow.windowMinutes == CodexConsumerProjection.monthlyWindowMinutes {
            let cachedMonthly = [cached.primary, cached.secondary, cached.tertiary]
                .compactMap(\.self)
                .first { $0.windowMinutes == CodexConsumerProjection.monthlyWindowMinutes }
            return self.codexBackfillingResetWindow(slotWindow, from: cachedMonthly)
        }
        return self.codexBackfillingResetWindow(
            CodexConsumerProjection.sourceRateWindow(for: lane, snapshot: snapshot),
            from: CodexConsumerProjection.sourceRateWindow(for: lane, snapshot: cached))
    }

    nonisolated static func codexMergedResetBackfillSnapshot(
        _ snapshots: [UsageSnapshot],
        now: Date = Date()) -> UsageSnapshot?
    {
        var primary = self.codexPreferredResetBackfillWindow(
            snapshots.enumerated().compactMap { index, snapshot in
                CodexConsumerProjection.sourceRateWindow(for: .session, snapshot: snapshot)
                    .map { (window: $0, updatedAt: snapshot.updatedAt, priority: index) }
            },
            now: now)
        var secondary = self.codexPreferredResetBackfillWindow(
            snapshots.enumerated().compactMap { index, snapshot in
                CodexConsumerProjection.sourceRateWindow(for: .weekly, snapshot: snapshot)
                    .map { (window: $0, updatedAt: snapshot.updatedAt, priority: index) }
            },
            now: now)
        let monthly = self.codexPreferredResetBackfillWindow(
            snapshots.enumerated().compactMap { index, snapshot in
                Self.monthlyRateWindow(in: snapshot)
                    .map { (window: $0, updatedAt: snapshot.updatedAt, priority: index) }
            },
            now: now)
        if let monthly, let monthlyReset = monthly.resetsAt {
            if primary == nil {
                primary = monthly
            } else if secondary == nil {
                secondary = monthly
            } else if let primaryReset = primary?.resetsAt, monthlyReset > primaryReset {
                primary = monthly
            } else if let secondaryReset = secondary?.resetsAt, monthlyReset > secondaryReset {
                secondary = monthly
            }
        }
        guard primary != nil || secondary != nil else { return nil }
        return UsageSnapshot(
            primary: primary,
            secondary: secondary,
            updatedAt: snapshots.map(\.updatedAt).max() ?? now)
    }

    private nonisolated static func monthlyRateWindow(in snapshot: UsageSnapshot) -> RateWindow? {
        [snapshot.primary, snapshot.secondary, snapshot.tertiary]
            .compactMap(\.self)
            .first { $0.windowMinutes == CodexConsumerProjection.monthlyWindowMinutes }
    }

    private nonisolated static func codexPreferredResetBackfillWindow(
        _ windows: [(window: RateWindow, updatedAt: Date, priority: Int)],
        now: Date) -> RateWindow?
    {
        windows
            .filter { ($0.window.resetsAt ?? .distantPast) > now }
            .max { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt < rhs.updatedAt
                }
                if lhs.priority != rhs.priority {
                    return lhs.priority < rhs.priority
                }
                let lhsReset = lhs.window.resetsAt ?? .distantPast
                let rhsReset = rhs.window.resetsAt ?? .distantPast
                if lhsReset != rhsReset {
                    return lhsReset < rhsReset
                }
                return (lhs.window.windowMinutes ?? 0) < (rhs.window.windowMinutes ?? 0)
            }
            .map(\.window)
    }

    private nonisolated static func codexBackfillingResetWindow(
        _ window: RateWindow?,
        from cached: RateWindow?) -> RateWindow?
    {
        guard let cached,
              let resetsAt = cached.resetsAt,
              resetsAt > Date()
        else {
            return window
        }
        if let window {
            return window.backfillingResetTime(from: cached)
        }
        guard let windowMinutes = cached.windowMinutes, windowMinutes > 0 else { return nil }
        return RateWindow(
            usedPercent: cached.usedPercent,
            windowMinutes: windowMinutes,
            resetsAt: resetsAt,
            resetDescription: cached.resetDescription)
    }
}

extension ProviderFetchOutcome {
    /// Backfills a successful Codex outcome's missing reset windows from one cached snapshot.
    nonisolated func backfillingCodexResetWindows(from cached: UsageSnapshot?) -> ProviderFetchOutcome {
        guard let cached, case let .success(result) = self.result else { return self }
        return self.replacingUsage(UsageStore.codexBackfillingResetWindows(
            result.usage.scoped(to: .codex),
            from: cached))
    }
}
