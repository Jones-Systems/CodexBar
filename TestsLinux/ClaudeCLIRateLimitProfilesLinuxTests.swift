import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct ClaudeCLIRateLimitProfilesLinuxTests {
    private actor Launches {
        private(set) var profiles: [String] = []

        func record(_ profile: String) {
            self.profiles.append(profile)
        }
    }

    /// The `/usage` endpoint limits one signed-in account, so only that account's checks may pause.
    @Test
    func `a rate limited profile does not pause another profile`() async {
        let limited = ["CLAUDE_CONFIG_DIR": "/nonexistent/limited"]
        let healthy = ["CLAUDE_CONFIG_DIR": "/nonexistent/healthy"]
        let launches = Launches()

        for (name, environment) in [("limited", limited), ("healthy", healthy), ("limited", limited)] {
            let fetch: ClaudeStatusProbe.FetchOverride = { _, _, _ in
                await launches.record(name)
                if name == "limited" { throw ClaudeStatusProbeError.parseFailed(ClaudeCLIRateLimitGate.message) }
                return ClaudeStatusSnapshot(
                    sessionPercentLeft: 89,
                    weeklyPercentLeft: 83,
                    opusPercentLeft: nil,
                    accountEmail: nil,
                    accountOrganization: nil,
                    loginMethod: nil,
                    primaryResetDescription: nil,
                    secondaryResetDescription: nil,
                    opusResetDescription: nil,
                    rawText: "synthetic")
            }
            let fetcher = ClaudeUsageFetcher(
                browserDetection: BrowserDetection(cacheTTL: 0), environment: environment, dataSource: .cli)
            _ = try? await ProviderInteractionContext.$current.withValue(.background) {
                try await ClaudeCLIResolver.withResolvedBinaryPathOverrideForTesting("/usr/bin/true") {
                    try await ClaudeStatusProbe.withFetchOverrideForTesting(fetch) {
                        try await fetcher.loadLatestUsage(model: "sonnet")
                    }
                }
            }
        }

        // The healthy profile is checked, and its success does not end the limited profile's pause.
        #expect(await launches.profiles == ["limited", "healthy"])
    }
}
