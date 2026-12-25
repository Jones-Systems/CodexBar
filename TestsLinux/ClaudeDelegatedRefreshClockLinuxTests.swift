import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct ClaudeDelegatedRefreshClockLinuxTests {
    private actor Touches {
        private(set) var count = 0

        func increment() {
            self.count += 1
        }
    }

    @Test
    func `an attempt dated in the future does not hold back later refreshes`() async {
        typealias Coordinator = ClaudeOAuthDelegatedRefreshCoordinator
        let environment = ["CLAUDE_CONFIG_DIR": "/nonexistent/clock"]
        let touches = Touches()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        await Coordinator.withIsolatedStateForTesting {
            await ClaudeOAuthKeychainPromptPreference.withTaskOverrideForTesting(.always) {
                await KeychainAccessGate.withTaskOverrideForTesting(false) {
                    await Coordinator.withCLIAvailableOverrideForTesting(true) {
                        await Coordinator.withObservationPollDelaysOverrideForTesting([]) {
                            await Coordinator
                                .withTouchAuthPathOverrideForTesting({ _, _ in await touches.increment() }) {
                                    // The clock was a day ahead, then corrected.
                                    _ = await Coordinator.attempt(
                                        now: now.addingTimeInterval(86400), environment: environment)
                                    _ = await Coordinator.attempt(
                                        now: now, environment: environment)
                                    _ = await Coordinator.attempt(
                                        now: now.addingTimeInterval(80000), environment: environment)
                                }
                        }
                    }
                }
            }
        }
        #expect(await touches.count == 3)
    }
}
