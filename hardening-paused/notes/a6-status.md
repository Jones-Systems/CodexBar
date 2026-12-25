# A6 status at pause (base fd0f4d69d)
Paused on the coordinator's PAUSE message. No SECURITY-PRIVATE items. All line numbers are from wt/a6.

## Task 1 (own area sweep): finished, report delivered
Notes: n6/findings.md. Unapplied patches: n6/a6-1.patch (macOS test in it NOT RUN), n6/a6-installer.patch (79/79 installer tests passed with it).
Both passed `git apply --check` on wt/a6. n6/clone is a scratch clone with both applied, so it is not pristine source.

## Task 2 (try to disprove A7-1, A7-14, A7-13, A7-3, A8-1): in progress
Method so far: code reading only, plus one small Linux scratch run for A7-13 (n6/tz). No macOS code was built or run.

### A7-1 Overview drops the provider: CONFIRMED in code, low likelihood with cost tracking on
- StatusItemController+Menu.swift:574 drops the provider before fleet rows (:618, :657) are added.
- Contradicts docs/ui.md: failed reading keeps the fixed denominator and gives a lower-bound total; unresolved match leaves named rows and aggregate visible.
- Worse case than reported: with `omitsSummary` (:617) the summary card is not even shown, yet its error still removes every named account.
- Limits: isOverviewErrorOnly (MenuCardView+ModelHelpers.swift:256-266) needs tokenUsage and inlineUsageDashboard to be nil. Cost tracking turns itself on when local sources exist (SettingsStore+TokenCost.swift:18-33) and the style defaults to `both` (SettingsStore.swift:733), so a loaded cost snapshot prevents it. Left: costs off, no cost snapshot yet (e.g. just after launch), or cost snapshot cleared. A7's test sets costUsageEnabled=false.
- Claude is less exposed: the consumer auto pipeline keeps prior data (UsageStore+Refresh.swift:1366-1374). Codex account path removes it on the second failure (UsageStore+TokenAccounts.swift:1445-1451).
- Fix: right place, but test `overviewFleetAccountRows(for:)` not empty instead of `overviewFleetAccounts`. A single Claude profile has 1 account and 0 rows (OverviewFleetAccountsTests `single claude profile adds no row`), so the proposed test could show an error card that MenuCardModelTests `overview hides cards that only contain an error` expects hidden. Not run. No #97/#141 file touched.

### A7-14 unticking every source: CONFIRMED, low
- PreferencesSpendDashboardPane.swift:459 hides the filter when groups are empty; groups come from visible inputs (SpendDashboardModel.swift:308-311) while availableSources comes from all inputs (:305-307). Only writer of the hidden list in Sources is :1136. Hidden sources are still loaded (SpendDashboardController makeRequest/load do not filter them).
- Ways out without a fix: a new unhidden source appears (OpenCodex logs, another account or provider).
- Likelihood low with several accounts, but "untick all, then tick one" reaches it.
- Fix (drop the condition) is right and smallest; the view hides itself when there are no sources (:1104). The empty text "No local cost history yet" stays misleading.

### A7-13 share card shows tomorrow: CONFIRMED, low, happens on every share in the normal case
- ShareStatsPayload.swift:322 uses the exclusive end from SpendDashboardModel.swift:1014-1017. No existing test asserts the date text.
- Fix "-1 second" is right only when the Mac's zone equals (or is west of) the pinned cost zone; dataThrough formats in Calendar.current (:372). Scratch run, cost zone New York: London and Tokyo still show tomorrow with -1s. With -12h New York, Los Angeles, Honolulu and London are right, Tokyo still wrong. Exact fix: format with the cost calendar. -1s is acceptable for an owner who does not change zones.

### A7-3 "Runs out in X" freezes: leaning REFUTED as stated, not finished
- The signature includes `refreshing=` (+IconObservation.swift:75), refreshingProviders is observed (UsageStore+ObservationTokens.swift:52) and is set and cleared on each provider refresh (UsageStore+Refresh.swift:229-236). So updateIcons redraws the token on each refresh even if the percentage is unchanged. Staleness is about one refresh interval, unbounded only on Manual.
- Not checked: UsagePace eta formula. Expectation: with unchanged usage the estimate grows with time, so a minute tick would make it count up. If so, the fix adds a wake per minute for little gain.

### A8-1 history files rewritten: NO VERDICT
- Only n8/findings.md was read. Not read: UsageStore+PlanUtilization.swift, PlanUtilizationHistoryStore.swift, n8/a8-1.patch, n8/plan, n8/plan2.

## Next steps
1. A7-3: read Sources/CodexBarCore/UsagePace.swift and the duration text, then settle the verdict.
2. A8-1: read the files above; check the gating for loss at quit, crash, sleep and hour change, and what pace/forecast code reads after a restart; check whether the patch touches a #97 file.
3. Write n6/verdicts.md (only a heading so far) and send the report.

## State
wt/a6 clean, nothing committed or pushed by me. No background job of mine is running; the last container run (n6/tz) had ended.
