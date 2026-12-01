import Foundation

public enum AntigravityProviderDescriptor {
    public static let descriptor = ProviderDescriptor(
        id: .antigravity,
        metadata: ProviderMetadata(
            id: .antigravity,
            displayName: "Antigravity",
            sessionLabel: "Most used five-hour limit",
            weeklyLabel: "Most used weekly limit",
            opusLabel: nil,
            supportsOpus: false,
            supportsCredits: false,
            creditsHint: "",
            toggleTitle: "Show Antigravity usage",
            cliName: "antigravity",
            defaultEnabled: false,
            widgetSelectable: false,
            dashboardURL: "https://antigravity.google/docs/plans",
            statusPageURL: nil),
        branding: ProviderBranding(
            iconStyle: .init(provider: .antigravity),
            iconResourceName: "ProviderIcon-antigravity",
            color: ProviderColor(hex: 0x4285F4),
            confettiPalette: [ProviderColor(hex: 0x4285F4), ProviderColor(hex: 0x34A853)]),
        tokenCost: ProviderTokenCostConfig(
            supportsTokenCost: false,
            noDataMessage: { "Antigravity does not report costs through this source." }),
        presentation: ProviderUsagePresentation(extraRateWindowSelector: { $0.extraRateWindows ?? [] }),
        fetchPlan: ProviderFetchPlan(
            sourceModes: [.auto, .cli],
            pipeline: ProviderFetchPipeline(resolveStrategies: { _ in [AntigravityQuotaStrategy()] })),
        cli: ProviderCLIConfig(
            name: "antigravity",
            aliases: ["agy"],
            versionDetector: nil,
            browserSupportExemption: { _, _, _ in true }),
        configNormalizer: { config in
            if let source = config.source, source != .auto, source != .cli {
                config.source = .auto
            }
        })
}

private struct AntigravityQuotaStrategy: ProviderFetchStrategy {
    let id = "antigravity-cli-quota"
    let kind: ProviderFetchKind = .cli

    func isAvailable(_ context: ProviderFetchContext) async -> Bool {
        context.sourceMode == .auto || context.sourceMode == .cli
    }

    func fetch(_ context: ProviderFetchContext) async throws -> ProviderFetchResult {
        let usage = try await AntigravityQuota.fetch(environment: context.env)
        return self.makeResult(usage: usage, sourceLabel: "Antigravity CLI")
    }

    func shouldFallback(on _: Error, context _: ProviderFetchContext) -> Bool {
        false
    }
}
