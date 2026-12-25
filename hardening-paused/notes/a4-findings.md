# A4 working notes (effort=xhigh). Worktree wt/a4, base fd0f4d69d. Nothing committed. Scratch tests in TestsLinux/A4Scratch*.swift (delete before any commit).

## A4-1 (medium, PROVEN on Linux) one `codex app-server` launch per account per refresh
- Claim: every automatic refresh launches the Codex CLI once per visible Codex account on a personal plan, only to look for a monthly credit limit those plans do not have.
- Where: Sources/CodexBarCore/Providers/Codex/CodexProviderDescriptor.swift:648-660 (replacingWithCLIMonthlyLimitIfAvailable) and :838-843 (shouldTryCLIForMonthlyLimit); reached from fan-out Sources/CodexBar/UsageStore+TokenAccounts.swift:833-839 (includeCredits: true) and again from credits refresh Providers/Codex/UsageStore+CodexRefresh.swift:187 (UsageStore.swift:759 every automatic refresh).
- Trigger: usage source Auto (default), live or profile-home account (managed with workspace is exempt), credits balance 0, no reset credits. Real payloads carry balance "0E-10" (CodexUsageFetcherFallbackTests.swift:296).
- Proof (A4ScratchLaunchTests, fake CLI + stub transport): pro/plus/prolite: accounts=4 refreshes=3 -> app-server launches=12 each.
- N accounts -> N launches + 1 (credits refresh), up to 3 at once.
- Origin upstream: 516615424 added fallback; d2ef26296 (#3112) turned includeCredits on for fan-out. Existing test `usage-only O auth refresh does not launch CLI monthly limit enrichment` shows launches on plain refresh were not wanted.
- Fix (~10 lines): skip when usage.planType is a personal plan, sharing CodexSpendControlsMonthlyUsageGate's list plus prolite. Existing tests have no plan_type, so stay valid.
- Not measured: cost of one real codex launch.

## A4-2 (low/medium, count proven, macOS trace) N extra full account reloads on the main thread per stacked refresh
- Where: Sources/CodexBar/Providers/Codex/CodexSettingsStore.swift:266-303, cache keyed on activeSource (:281); fan-out passes a different activeSourceOverride per account (UsageStore+TokenAccounts.swift:835-838) so every one misses and rereads every auth.json twice.
- Measured (Linux, debug): authReads per load = 2 x homes (2->4, 4->8, 8->16, 12->24); load 2.5/5.1/10.2/14.5 ms incl. test fixture checks. So N accounts -> 2N^2 reads.
- Also JonesCodeProviderDiscovery.discover() + CodexFleetProfileDiscovery run before the cache check: 0.65 ms + 0.34 ms per access (debug), also on hits.
- Fix (~15-20 lines): keep one loaded snapshot, derive activeSource/activeStoredAccount. macOS only.

## A4-3 (low, trace; crash run in progress) Int(Double) trap on huge reset number
- CodexOAuthUsageFetcher.swift:330-331 `return Int(value)`, same in UsageFetcher.swift:699-700 (not my file). Trigger {"individual_limit":{"reset_at":1e30}}. Upstream. Needs a malformed server reply. Fix 1 line Int(exactly:).

## Owner decision / documented
- D1 managed accounts with a workspace id never recover an expired token via CLI (CodexProviderDescriptor.swift:143, :377). Deliberate: docs/codex.md, 91ed021fc, CodexOAuthExpiryPipelineTests.swift:426. Error text (CodexOAuthCredentials.swift:84) still promises a CLI retry. Possible narrowing: allow when selected workspace == auth.json default.
- D2 unreadable managed store switches selection to System permanently: CodexAccountReconciliation.swift:37 + persist at UsageStore+Refresh.swift:113. Resolution pinned by upstream test CodexAccountReconciliationTests.swift:618; rare.

## Ruled out
- CLI/app lost update on managed store; duplicate id crash in reconciler; cancelled login commit; symlinked auth.json swap; CodexBar redeeming refresh tokens; credits of previous owner persisted into a row (cleared in prepareCodexAccountScopedRefreshIfNeeded, UsageStore+CodexAccountState.swift:126-132); unknown reset-credit status (decodes to .unknown).

## Open
- fingerprint mismatch after CLI token rotation during refresh: is the fresh row dropped? (UsageStore+TokenAccounts.swift 447-547)
- live auth swap window, reset-credit list strict decode, OpenAIWeb/**, WebKit, CLI session/probe, dashboard authority/strategy, cookie files.

## Progress 2
- Ruled out: CodexCLISession account mix-up (CodexStatusProbe/CodexCLISession have no production caller, only tests); OpenAIDashboardWebViewCache + WebKitTeardown leaks (read end to end, entries closed on evict/idle/invalidation); CodexWebDashboardStrategy fail-closed on wrong/ambiguous account; OpenAIDashboardWebsiteDataStore keys include email+scope+fork identity.
- A4-4 (low, deliberate + pinned): Jones prunedCodexAccountSnapshots (UsageStore+CodexAccountState.swift:145-165, 9c8cd86b6) requires equal auth fingerprint, so a normal token rotation drops that account's cached row, credits and weekly reset candidate at next refresh start (UsageStore+Refresh.swift:263 -> :hydrateSelected). If that fetch fails on network, card shows error with no numbers; if it succeeds, weekly reset confirmation is skipped (no previous). Upstream codexPriorSnapshotAccountMatches (UsageStore+TokenAccounts.swift:1113) and the file store (CodexAccountUsageSnapshotStore.swift:135) deliberately ignore fingerprint when workspace id matches. Pinned by CodexSelectedAccountCacheTests "cached rows from removed or changed owners are pruned before hydration" (last case) -> owner decision, not a fix.
- A4-5 (low, upstream): stacked refresh already publishes selected account credits (UsageStore+TokenAccounts.swift:1394-1407), then scheduleCreditsRefreshIfNeeded (UsageStore.swift:759) fetches usage+reset credits (+CLI) again for the same account: +2 HTTP requests and +1 CLI launch each refresh.
- Crash proof run btu7u9m0g queued for a machine slot (A4_CRASH marker in wt/a4/.build).
- A4-7 (low, upstream, trace): offline refresh wipes cached web cookies: OpenAIDashboardBrowserCookieImporter.swift evaluateCandidate generic catch -> .unknown (:640ish) -> importManualCookies throws noMatchingAccount(found: []) -> importBestCookies clears CookieHeaderCache -> next refresh must reread the browser.
- Read end to end: importer, WebViewCache, WebKitTeardown, WebsiteDataStore, CodexWebDashboardStrategy, StatusProbe(+Isolation), CLISession, LaunchGate, LoginFlow, WeeklyResetConfirmation, ConsumerProjection first 420 lines.
- A4-3 PROVEN: decoding {"rate_limit":{},"individual_limit":{"limit":10,"used":1,"reset_at":1e30}} with CodexOAuthUsageFetcher._decodeUsageResponseForTesting kills the test process (signal 4).
- A4-1 candidate fix drafted in wt/a4 (uncommitted) and saved to n4/a4-1-candidate.patch; being tested, then reverted from the worktree until the lead says go.
- CodexDashboardAuthority read: same email with two workspace ids -> displayOnly, no mix-up.
- A4-1 candidate fix run: launches 12 -> 0 for pro/plus/prolite (4 accounts x 3 refreshes); 237 Linux tests matching Codex pass with the fix in place. Patch: n4/a4-1-candidate.patch. Control run for enterprise/unknown plan next.
- Control: enterprise and unknown plan still launch 12 times with the fix (behaviour kept). Worktree reverted and clean; scratch tests kept in n4/A4Scratch*.swift, patch in n4/a4-1-candidate.patch. swiftformat clean.
