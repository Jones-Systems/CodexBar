import CodexBarCore
import Foundation

enum MenuBarMetricWindowResolver {
    static func rateWindow(
        preference: MenuBarMetricPreference,
        provider: UsageProvider,
        snapshot: UsageSnapshot?,
        now: Date = Date())
        -> RateWindow?
    {
        guard let snapshot else { return nil }
        let presentation = ProviderDescriptorRegistry.descriptor(for: provider).presentation
        let metric = Self.providerMetric(preference)
        switch presentation.menuBarWindow(context: ProviderMenuBarWindowContext(
            metric: metric,
            snapshot: snapshot,
            now: now))
        {
        case let .resolved(window):
            return window
        case .unhandled:
            break
        }
        switch preference {
        case .extraUsage:
            return Self.extraUsageWindow(snapshot: snapshot)
        case .primary:
            return Self.requestedWindow(
                provider: provider,
                snapshot: snapshot,
                lanes: presentation.requestedMenuBarLaneOrder(for: .primary))
        case .secondary:
            return Self.requestedWindow(
                provider: provider,
                snapshot: snapshot,
                lanes: presentation.requestedMenuBarLaneOrder(for: .secondary))
        case .primaryAndSecondary:
            // Claude accounts that only expose an enterprise/extra-usage spend limit have no real
            // session/weekly lanes; surface the spend limit (as `.automatic` does) instead of an empty
            // or 0% placeholder lane.
            return Self.mostConstrainedWindow(
                primary: snapshot.primary,
                secondary: snapshot.secondary,
                tertiary: nil)
        case .automatic:
            return Self.automaticWindow(
                presentation: presentation,
                snapshot: snapshot,
                now: now)
        }
    }

    static func automaticSelectionPrioritizesExhaustedWindow(for provider: UsageProvider) -> Bool {
        ProviderDescriptorRegistry.descriptor(for: provider).presentation
            .automaticSelectionPrioritizesExhaustedWindow
    }

    private static func automaticWindow(
        presentation: ProviderUsagePresentation,
        snapshot: UsageSnapshot,
        now: Date)
        -> RateWindow?
    {
        _ = now
        if presentation.automaticSelectionPrioritizesExhaustedWindow,
           let exhausted = exhaustedWindow(
               primary: snapshot.primary,
               secondary: snapshot.secondary,
               tertiary: snapshot.tertiary)
        {
            return exhausted
        }
        if let primary = snapshot.primary, !primary.isSyntheticPlaceholder {
            return primary
        }
        return snapshot.secondary
    }

    private static func providerMetric(_ preference: MenuBarMetricPreference) -> ProviderMenuBarMetric {
        switch preference {
        case .automatic: .automatic
        case .primary: .primary
        case .secondary: .secondary
        case .primaryAndSecondary: .primaryAndSecondary
        case .extraUsage: .extraUsage
        }
    }

    private static func requestedWindow(
        provider _: UsageProvider,
        snapshot: UsageSnapshot,
        lanes: [ProviderUsageLane]) -> RateWindow?
    {
        ProviderUsagePresentation.window(in: snapshot, following: lanes)
    }

    private static func mostConstrainedWindow(
        primary: RateWindow?,
        secondary: RateWindow?,
        tertiary: RateWindow?)
        -> RateWindow?
    {
        let windows = [primary, secondary, tertiary]
            .compactMap(\.self)
            .filter { !$0.isSyntheticPlaceholder }
        guard !windows.isEmpty else { return nil }
        return windows.max(by: { $0.usedPercent < $1.usedPercent })
    }

    private static func exhaustedWindow(
        primary: RateWindow?,
        secondary: RateWindow?,
        tertiary: RateWindow?)
        -> RateWindow?
    {
        [primary, secondary, tertiary]
            .compactMap(\.self)
            .first { !$0.isSyntheticPlaceholder && $0.usedPercent >= 100 }
    }

    /// The Claude spend-limit window when the account only exposes an enterprise/extra-usage spend limit
    /// and has no real session/weekly quota lanes (`primary` nil, a `.spendLimit` window, or an explicitly
    /// marked placeholder). Lets the automatic and combined metrics surface the spend limit instead of an empty
    /// or 0% placeholder lane. Returns nil for accounts that expose genuine quota lanes.
    static func claudeSpendLimitWindow(snapshot: UsageSnapshot) -> RateWindow? {
        let presentation = ProviderDescriptorRegistry.descriptor(for: .claude).presentation
        switch presentation.menuBarWindow(context: ProviderMenuBarWindowContext(
            metric: .automatic,
            snapshot: snapshot,
            now: .now))
        {
        case let .resolved(window):
            return window
        case .unhandled:
            return nil
        }
    }

    private static func extraUsageWindow(snapshot: UsageSnapshot?) -> RateWindow? {
        guard let cost = snapshot?.providerCost, cost.limit > 0 else { return nil }
        let usedPercent = max(0, min(100, (cost.used / cost.limit) * 100))
        return RateWindow(
            usedPercent: usedPercent,
            windowMinutes: nil,
            resetsAt: cost.resetsAt,
            resetDescription: nil)
    }
}
