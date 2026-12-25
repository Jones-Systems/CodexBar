# A1 status at pause (effort=xhigh, 2026-12-25)

Paused by order of the owner. Nothing is committed or pushed by A1. No security findings.

## 1. Own area (Claude sign-in, saved logins, profiles): swept, report already delivered

- **A1-1, medium, upstream code.** One Claude profile's CLI rate limit pauses background CLI checks for every profile, and
  another profile's success ends the limited one's pause.
  - Where: `Sources/CodexBarCore/Providers/Claude/ClaudeCLIRateLimitGate.swift:4` (one key for all profiles), used in
    `Sources/CodexBarCore/Providers/Claude/ClaudeUsageFetcher.swift:709, 721, 734, 741`.
  - Proof (Linux, run): `TestsLinux/ClaudeCLIRateLimitProfilesLinuxTests.swift` fails on the current code with
    `Expectation failed: await launches.profiles == ["limited", "healthy"]`.
  - Not proved by a run: the effect on the app's rows (macOS only), and that the real limit is per account.
- **A1-2, low, upstream code.** A repair attempt dated in the future (clock moved back) blocks background Claude login
  repairs until the clock catches up. Needs prompt mode Always.
  - Where: `Sources/CodexBarCore/Providers/Claude/ClaudeOAuth/ClaudeOAuthDelegatedRefreshCoordinator.swift:349, 363, 620`.
  - Proof (Linux, run): `TestsLinux/ClaudeDelegatedRefreshClockLinuxTests.swift` fails with
    `Expectation failed: await touches.count == 3`.
- **Fixes: drafted, NOT applied.** `n1/proposed.patch` covers both. It does not contain the two new tests.
  In a scratch copy (deleted) both tests passed, and `swift test --filter Claude` on Linux passed 78 tests in 16 suites.
  Not run: macOS tests, `make test`, `make check`, full Linux suite, swiftlint (missing libsourcekitdInProc.so).
- No other agent has tried to disprove A1-1 or A1-2, as far as A1 knows.
- Rule-outs and notes: `n1/findings.md`.

Worktree `wt/a1`: only the two untracked test files above. Both FAIL without the patch, by design, so committing them
alone turns the Linux tests red.

## 2. Disprove task: stopped part way

All of this is from reading the code. A1 ran nothing for it. `n1/verdicts.md` was never written; this section replaces it.

### A8-2 (spend model parses day strings repeatedly): provisional PARTLY
- Holds: each daily entry is parsed about five times per build. `Sources/CodexBar/SpendDashboardModel.swift` 574, 807, 833
  (reached from both the input summary and the token activity summary) and 942, plus each project day at 686.
- Holds: Overview has no cache of the built model. `StatusItemController+OverviewSpend.swift:185-226` builds on every call,
  from `StatusItemController+Menu.swift:583`.
- Overstated: "every Overview menu build" is not every menu open. `StatusItemController+MenuTracking.swift:183-185` returns
  early when nothing changed since the last render, and `rebuildMenuContent` can reuse cached tab content.
- Cost tracking is off by default (`SettingsStore.swift:491`).
- A8's timings use 365 active days for every account and, in the larger cases, 20 projects x 40 days. Read them as heavy
  cases. A1 did not re-measure.
- Fix: the timed version uses a file-level `nonisolated(unsafe)` dictionary, which is fine for timing but not for shipping.
  Keying by the string alone is right today only because a build uses one calendar and `bucketCalendar` ignores the
  provider. Prefer one parsed map created in `build` and passed down.
- Unchecked idea: the Overview summary reads only `model.groups`, so it may not need the 365-day token activity at all.

### A7-2 (expanded card uses the active account's learned pace): provisional CONFIRMED by trace, opt-in only
- `UsageStore+HistoricalPace.swift:23-32` compares the dataset's key with the ACTIVE account
  (`CodexOwnershipContext.swift:16-24`), never with the card's account. `StatusItemController+MenuCardModel.swift:216-223`
  passes no account.
- Precedent: 5299999a6 "fix: scope override forecast histories" added per-account history for the session forecast on these
  cards. The weekly pace call still passes no account.
- Needs Historical tracking on (default off, `SettingsStore.swift:479`), Work days Automatic, and at least 3 complete
  recorded weeks for the active account (`HistoricalUsagePace.swift:829, 856`).
- Not proved numerically. No test for this case seen in the parts of the pace tests A1 read; not searched fully.
- Concerns with the proposed fix (compare `historySelection.accountKey` with the dataset key):
  - Both keys can be nil, which would match. Require a non-nil key.
  - The card's key comes from the visible account (`CodexOwnershipContext.swift:76-88`), the dataset's from the runtime
    identity (`:21-43`). If they differ for the same account, the active account's own card would drop to linear pace and
    disagree with the menu bar. Not checked whether this happens.

### A5 F-text-unpriced: NOT STARTED, no verdict
Only A5's notes were read. PRs #131 and #140 were not compared.

### A5-1 (deleted parent rollout freezes `cost`): NOT STARTED, no verdict
Only A5's notes were read. They say it is proved with `n5/tools/missing_parent.py`. A1 did not reproduce it.

## 3. Next steps, if resumed
1. A7-2: compute one numeric example with the real evaluator, and check whether the two keys match for the active account.
2. A8-2: re-measure with smaller realistic histories, and compare a passed-down map with skipping token activity.
3. A5 F-text-unpriced: read the notice and coverage code, then compare with PRs #131 and #140.
4. A5-1: reproduce with a copy of A5's script, find the root-cause line, how long the freeze lasts, and how an owner gets there.
5. Get A1-1 and A1-2 challenged by another agent before applying `n1/proposed.patch` together with the two tests.

## 4. Processes
A1's container runs were all foreground with `--rm` and had finished before the pause. A1 has no background work.
