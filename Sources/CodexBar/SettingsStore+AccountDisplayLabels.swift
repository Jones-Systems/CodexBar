import CodexBarCore
import Foundation

extension SettingsStore {
    static let accountDisplayLabelOverridesKey = "accountDisplayLabelOverrides"

    func accountDisplayLabel(
        provider: UsageProvider,
        profileIdentity: String,
        verifiedAlias: String? = nil,
        discoveredName: String? = nil) -> String
    {
        JonesAccountDisplayLabel.resolve(
            provider: provider,
            profileIdentity: profileIdentity,
            verifiedAlias: verifiedAlias,
            discoveredName: discoveredName,
            override: self.accountDisplayLabelOverride(provider: provider, profileIdentity: profileIdentity))
    }

    func accountDisplayLabelOverride(provider: UsageProvider, profileIdentity: String) -> String? {
        let key = JonesAccountDisplayLabel.overrideKey(provider: provider, profileIdentity: profileIdentity)
        let overrides = self.userDefaults.dictionary(forKey: Self.accountDisplayLabelOverridesKey) as? [String: String]
        guard let label = overrides?[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
            return nil
        }
        return label
    }

    func setAccountDisplayLabel(_ label: String?, provider: UsageProvider, profileIdentity: String) {
        let key = JonesAccountDisplayLabel.overrideKey(provider: provider, profileIdentity: profileIdentity)
        var overrides = self.userDefaults.dictionary(forKey: Self.accountDisplayLabelOverridesKey)
            as? [String: String] ?? [:]
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        overrides[key] = trimmed?.isEmpty == false ? trimmed : nil
        self.userDefaults.set(overrides, forKey: Self.accountDisplayLabelOverridesKey)
    }

    func claudeNativeProfileDisplayLabel(for profile: ClaudeFleetProfileDiscovery.Profile) -> String {
        let identity = JonesAccountDisplayLabel.claudeProfileIdentity(
            alias: profile.alias, home: profile.home, configDirectory: profile.configDirectory)
        let legacyIdentity = profile.legacyAlias.map {
            JonesAccountDisplayLabel.claudeProfileIdentity(
                alias: $0, home: profile.home, configDirectory: profile.configDirectory)
        }
        // Provider-specific by design: Claude native profiles check current and legacy profile identity overrides.
        return JonesAccountDisplayLabel.resolve(
            provider: .claude,
            profileIdentity: identity,
            verifiedAlias: profile.alias,
            discoveredName: profile.displayName,
            override: self.accountDisplayLabelOverride(provider: .claude, profileIdentity: identity)
                ?? legacyIdentity.flatMap { self.accountDisplayLabelOverride(provider: .claude, profileIdentity: $0) })
    }

    func codexAccountDisplayLabel(for account: CodexVisibleAccount) -> String {
        self.accountDisplayLabel(
            provider: .codex,
            profileIdentity: JonesAccountDisplayLabel.codexProfileIdentity(for: account),
            verifiedAlias: JonesAccountDisplayLabel.codexAlias(for: account),
            discoveredName: account.jonesCodeDisplayName)
    }

    func codexAccountDisplayLabels(for accounts: [CodexVisibleAccount]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, self.codexAccountDisplayLabel(for: $0)) })
    }
}
