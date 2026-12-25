# A1 (Claude sign-in, saved logins, account profiles) - effort=xhigh

## A1-1 (medium) one Claude profile's CLI rate limit pauses every other profile
- Claim: `ClaudeCLIRateLimitGate` keeps one process-wide `blockedUntil`, so a 429 for profile A stops background CLI checks for B, C...; B's success also clears A's pause.
- Where: Sources/CodexBarCore/Providers/Claude/ClaudeCLIRateLimitGate.swift:4 (single key), used in ClaudeUsageFetcher.swift:709, 721, 734, 741 (loadViaCLI). Upstream file (17a2efaef, 2026-06-22), predates Jones multi-profile rows.
- Trigger: 2+ native profiles, background refresh, selected profile limited. Main runs first each cycle: gate expired -> 429 -> gate re-armed -> all side rows blocked in the same cycle. Repeats every cycle while main stays limited.
- Wrong: side rows keep old numbers with error=nil (UsageStore+ClaudeNativeProfileAccounts.swift:154-157) or show "rate limited" for an account that is not.
- Proof: TestsLinux/ClaudeCLIRateLimitProfilesLinuxTests.swift FAILS on main: launches == ["limited"], expected ["limited","healthy"].
- Precedent: OAuth gate is per token (e61c31f7f "isolate Claude OAuth rate limits" #1956).
- Fix (proposed, not applied): key by credentialsProfileIdentifier(environment:), about 15 lines. ClaudeUsageFetcher/ClaudeCLIRateLimitGate may belong to another area.

## Ruled out so far
- L3 login with selected native profile: guarded, ClaudeProviderImplementation.runLoginFlow returns false when selected.
- L2 side row stays without error on timeouts/429: same behaviour as the main path (UsageStore+Refresh.swift ~1387), deliberate (505bace38).
- L1 ad-hoc rebuild makes cached "oauth" Keychain item unreadable: Auto still falls back; only explicit OAuth with no credentials file. Low, not reproduced, by-design upstream.
- L6 clock moved back: CORRECTION - in `.always` prompt mode a background delegated refresh IS allowed, so a future `lastAttemptAt` can hold it back. See A1-2 (to prove).
- L4 repeated discover(): debug build, parse+resolve 0.20 ms (377 B), 1.1 ms (10 KB), 10.7 ms (98 KB). ~10 calls per menu open. Not worth a fix.
- `.claude.json` decoding: debug build 0.15 ms (39 KB), 1.4 ms (773 KB), 7.3 ms (3.9 MB); ~12 per profile per refresh. Small next to one `claude` launch. Not worth a fix.

## A1-2 (low) clock moved back: Claude cooldowns with a date in the future hold until the clock catches up
- Where: ClaudeOAuthDelegatedRefreshCoordinator.swift reserveAttemptIfNotInCooldown / isInCooldown / cooldownRemainingSeconds (upstream): `now.timeIntervalSince(lastAttemptAt) < cooldown` is true for a negative age. Value is persisted in UserDefaults, so a restart does not help. Same pattern: ClaudeCLIUsageSpawnThrottle.lookup (in memory; reuses old numbers in background).
- Trigger: clock was a day ahead at one attempt, then corrected; prompt mode Always, background, expired CLI-owned login. A user refresh repairs it.
- Proof: TestsLinux/ClaudeDelegatedRefreshClockLinuxTests.swift FAILS: outcomes [attemptedFailed, skippedByCooldown, skippedByCooldown], third one 80,000 s after the correction.
- Fix: also require age >= 0, as Jones code already does in ClaudeOAuthRejectedLogin.swift (recorded(for:)). 3 lines.
- Candidate fixes for A1-1 and A1-2: /tmp/claude-0/s/709415252679/scratchpad/n1/proposed.patch (not applied in wt/a1). In a scratch copy both proof tests passed and "--filter Claude" gave 78 tests in 16 suites passed (Linux). macOS tests parsed only, not run. swiftlint not run (libsourcekitdInProc.so missing).
- ClaudeSwap menu + refresh read: switch is serialized, prior rows kept on error. Nothing found.
