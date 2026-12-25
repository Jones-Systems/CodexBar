# A8 findings (work file, effort=xhigh)

## A8-1 (medium, upstream code) plan-utilization history rewritten on nearly every refresh although nothing changed
- Where: Sources/CodexBar/UsageStore+PlanUtilization.swift segmentPeakEntry (tiesUsageAndIsMoreRecent) -> buckets differ -> revision bump + persistence enqueue; Sources/CodexBar/PlanUtilizationHistoryStore.swift save (only skips byte-identical data).
- Trigger: any refresh with unchanged usage inside the same hour; the entry's capturedAt moves, so all accounts' files are re-encoded and rewritten.
- Proof: scratch program n8/plan (real store + real merge logic, synthetic data, -O, Linux container, 12 refreshes/hour):
    codex 1 + claude 1, 60 d : 193 MB/day, 16 s cpu/day
    codex 1 + claude 1, 365 d: 1177 MB/day, 97 s cpu/day
    codex 5 + claude 3, 60 d : 728 MB/day, 61 s cpu/day
    codex 5 + claude 3, 180 d: 2183 MB/day, 194 s cpu/day
    codex 5 + claude 3, 365 d: 4428 MB/day, 367 s cpu/day
  (1/6 of that at the 30-minute adaptive idle cadence)
- Fix (~15-20 lines): keep updating memory every time; enqueue persistence only if something other than the current hour's capturedAt / drifting resetsAt changed.
- Not run on macOS.

## C16 (low, upstream) Debug pane "rerun provider autodetect" does nothing: force not passed on (SettingsStore.swift rerunProviderDetection, SettingsStore+ProviderDetection.swift:41 guard)
## C17 (low, upstream) widget switcher saves the [.codex] fallback when the snapshot fails to load once (CodexBarWidgetProvider.swift makeEntry)
## C18 (low, upstream, trigger unverified) one backwards-moving session reset disables SessionEquivalentForecast until it ages out
## C2 (low, owner decision) Claude OAuth history owner id depends on the refresh token; rotated token = new bucket, buckets never pruned; rotation by Claude Code not verified
## C15 (low) startup-only race: account == nil sample may be filed under a newly selected account after awaiting history load

## In progress
- C12b: SpendDashboardModel.build runs on the main actor for every dashboard load and every Overview menu build; measuring (n8/spend.log, .build/a8spend in wt/a8)

## Ruled out / dropped
- C3, C10 re-alert after recovery and after restart: documented design (docs/superpowers/specs/2026-07-01-predictive-pace-warning-notifications-design.md l.55, 62)
- C4 cost catch-up stop/accelerate: no callers in Sources
- C5 fleetSnapshots never written in Sources; non-Codex accountInfo gated by usesAccountFallback
- C6 OpenAIDashboardCacheStore.load on main: only on menu/settings card builds, low (A4's area)
- C8 provider fetch hang: HTTP 30 s request / 90 s resource timeouts, Codex RPC 8 s / 3 s; no overall watchdog, other strategies not each verified
- C11 token cost early retry: retried at the next scheduled pass only, not a tight loop; intended (TokenFetchRetry comment)
- C14 duplicate Codex account ids
- Timers after sleep/wake, overlap, reset boundary, startup retry, pace arithmetic, burn-down geometry (NaN/zero/past reset), spend model arithmetic (overflow, NaN, empty)

## A8-1 update: fix logic measured (n8/plan2, log n8/plan2.log)
 AFTER gating (persist only when more than the open hour's timestamps changed), same synthetic idle hour:
    1+1 acct 60 d: 193 -> 24 MB/day, 15 -> 1 s cpu; 1+1 365 d: 1177 -> 149 MB, 89 -> 7 s; 5+3 60 d: 728 -> 86 MB, 55 -> 4 s; 5+3 365 d: 4428 -> 523 MB, 336 -> 28 s
 Equivalence: 200 random runs x 400 refreshes (usage steps, resets, jitter, missing resetsAt): mismatches=0, saves 79875 -> 24713; skipped files lag only in the newest entry's timestamps (< 1 h), same content after next real change.

## A8-2 (low-medium, upstream code) Spend model build re-parses each day string many times, on the main thread at every Overview menu build and dashboard publish
- Where: Sources/CodexBar/SpendDashboardModel.swift day(_:provider:displayCalendar:) called ~5x per daily entry + per project day; callers on main: StatusItemController+Menu.swift:583 (each Overview build), SpendDashboardController.rebuildModel.
- Proof (n8/spend2.log; real model source, synthetic 365-day input, -O): 1+1 accounts 13.6 -> 3.4 ms; with 20 projects x 40 days 18.9 -> 3.8 ms; 5 Codex + 1 Claude 56.8 -> 7.9 ms; output hash identical.
- Fix: remember parsed day per string for the duration of one build (~12 lines). Only when cost tracking is on (default off).
- Patch draft for A8-1 in n8/a8-1.patch (uncommitted, not compiled on macOS)
- A8-1 patch now has a regression test (repeated reading within the hour leaves the history file alone until usage changes); swiftformat clean, swiftc -parse rc=0; NOT compiled or run on macOS. Worktree reverted to clean; patch in n8/a8-1.patch.
- A8-2 sources in n8/spend (SpendDashboardModel.fixed.swift = with day memo).
- C17/C18 demoted: triggers not demonstrated.
- All files of the area read; ready for the report.
