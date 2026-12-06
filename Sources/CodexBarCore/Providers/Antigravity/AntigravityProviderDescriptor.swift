import Foundation

public enum AntigravityProviderDescriptor {
    private static let ambientCredentialKeys: Set<String> = [
        "GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_APPLICATION_CREDENTIALS",
        "GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_LOCATION", "GOOGLE_CLOUD_QUOTA_PROJECT",
        "GOOGLE_GENAI_USE_VERTEXAI", "GCLOUD_PROJECT", "CLOUDSDK_CORE_PROJECT",
        "AGY_ACP_CCPA_PROJECT", "AGY_ACP_ENABLE_OAUTH",
    ]

    public static func environment(
        base: [String: String],
        profile: JonesCodeProviderDiscovery.AntigravityProfile?,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> [String: String]
    {
        guard let profile else { return base }
        var environment = base.filter { !self.ambientCredentialKeys.contains($0.key) }
        environment["GEMINI_HOME"] = profile.geminiHomePath
        environment["AGY_ACP_FORCE_FILE_STORAGE"] = "1"
        if profile.authMethod == "oauth-personal", environment["SSH_CONNECTION"]?.isEmpty != false {
            environment["SSH_CONNECTION"] = "127.0.0.1 0 127.0.0.1 0"
        }
        if let binary = profile.binaryPath, binary.hasPrefix("/"), isExecutable(binary) {
            environment["ANTIGRAVITY_CLI_PATH"] = binary
        }
        return environment
    }

    public static let descriptor = ProviderDescriptor(
        id: .antigravity,
        metadata: ProviderMetadata(
            id: .antigravity,
            displayName: "Antigravity",
            sessionLabel: "Session",
            weeklyLabel: "Weekly",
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

extension ProviderConfig {
    public var antigravityJonesCodeInstanceID: String? {
        get { self.extensionValue(forKey: "antigravityJonesCodeInstanceID") }
        set { self.setExtensionValue(newValue, forKey: "antigravityJonesCodeInstanceID") }
    }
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
