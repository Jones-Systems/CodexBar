# A7 findings (menus, cards, icons, settings UI, charts) - effort=xhigh - base fd0f4d69d
No fixes applied. Only uncommitted change in wt/a7: two proof tests (A7-1, A7-13), macOS-only, parsed/formatted but NOT run.

## A7-1 medium, Jones rows behind an upstream filter
Claim: Overview drops all of a provider's account rows and its Total remaining row when the selected login's card is error-only.
Where: StatusItemController+Menu.swift:571-576 (guard !isOverviewErrorOnly -> nil), fleet rows only added later (~617-622, ~657-658). isOverviewErrorOnly: MenuCardView+ModelHelpers.swift:256-266.
Trigger: selected Codex login fails twice running (UsageStore+TokenAccounts.swift:1445-1451 sets error, removes snapshot; Claude UsageStore+Refresh.swift:1374-1402), no credits/cost/dashboard/placeholder.
Effect: healthy accounts vanish from Overview though the provider tab still lists them (+Menu.swift:700-728).
Proof: line trace; MenuCardModelTests.swift:10-31 shows error+nil snapshot => isOverviewErrorOnly. New test in OverviewFleetAccountsTests (not run, needs macOS).
Fix (1 line): guard !model.isOverviewErrorOnly || !self.overviewFleetAccounts(for: provider).isEmpty else { return nil }

## A7-2 medium but opt-in, upstream
Expanded Codex card of a non-selected account uses the ACTIVE account's learned history for weekly pace / runs out.
+MenuCardModel.swift:216-223 -> UsageStore+HistoricalPace.swift:23-32 (codexHistoricalDataset keyed by active account). Needs historicalTrackingEnabled (default false, SettingsStore.swift:479) and Work days = Automatic.
Fix: for override cards use learned history only if historySelection.accountKey == codexHistoricalDatasetAccountKey, else linear pace. Touches a file outside my area. Not numerically proved.

## A7-3 low/medium, upstream
Menu bar "Runs out" token freezes while percentage is unchanged: +IconObservation.swift:131-189 signs run-out only for conditionals (155); +CountdownRefresh.swift:240-259 ticks only for conditional metrics; skip at StatusItemController.swift:526-540. Hidden if layout also has a reset countdown. Fix ~4-6 lines. Trace only.

## A7-4 low, Jones
Aggregate "Runs out" shows weekday+time only, for dates up to 28 days ahead: JonesAccountAggregate.swift:45-51,67-77. Ambiguous beyond 6 days.

## A7-5 low, upstream, wasted work
updateIcons -> stopLoadingAnimation -> stopBlinking = ~3 applyIcon passes per tick in merged mode. StatusItemController.swift:683-718; +Animation.swift:1251-1255,1277-1289,76-88. Not timed.

## A7-6 low/medium perf, mixed
Uncached discovery file reads on the main thread while building menus. Measured per call (Linux, -O, 300 iterations, synthetic files): JonesCodeProviderDiscovery 0.280 ms (3 KB) / 0.906 ms (69 KB); ClaudeFleetProfileDiscovery 0.503 / 0.968 ms. ~25+ calls per merged open is a STATIC ESTIMATE => ~15-30 ms, not measured.

## A7-9 low privacy, upstream
TokenAccountSwitcherView (+SwitcherViews.swift:1420-1431, built +Menu.swift:1044-1078) ignores hidePersonalInfo in title/tooltip. Claude token accounts in segmented layout only.

## A7-10 low, l10n
86 keys used in code missing from en.lproj (list: n7/l10n.out); other languages show English. 0 format mismatches in 191 calls.

## A7-11 low, Jones
menuIdentitySignature (+MenuTracking.swift:335-384) omits Claude native profile rows; instant open can briefly show a stale roster, self-corrects.

## A7-12 low (downgraded), upstream mechanism, Jones compact rows affected
Reopening with no store change since last render keeps old "Resets in" text: +MenuTracking.swift:183-185, signature has no clock (+MenuRefreshScheduling.swift:108-144), no age-based refresh at open by design (+Menu.swift:1172-1176). Staleness is bounded by the refresh interval: ~2-5 min on adaptive/5 min, 30 min on 30 min, unbounded on Manual. Trace only.

## A7-13 low, upstream (NEW)
Share image and copied text say "Data through <tomorrow>": ShareStatsPayload.swift:322 uses chartDomain.upperBound, which is start of the day AFTER today (SpendDashboardModel.swift:996-1000,1014-1017); shown at ShareStatsPayload.swift:443, ShareStatsCardView.swift:225. Existing ShareStats tests use a zero-length domain, so miss it.
Proof: scratch n7/share/main.swift (functions copied verbatim) - run pending. New test in SpendDashboardModelTests (not run).
Fix (1 line): use upperBound minus 1 second.

## Minor, unverified
MenuCardMetricTiming.swift:19 fixed America/New_York, no zone shown (documented). +ResetPresentation.swift:18-20,43-47 accessibility title generic. PreferencesCodexAccountsSection.swift:257-263 .disabled on Picker rows probably ignored. Agent Sessions host field saves per keystroke (PreferencesMenuPane.swift:141-144), so a part-typed host can be contacted (AgentSessionsStore.swift:186-213).

## Ruled out
A7-7 height cache key; A7-8 stacked Codex cards unreachable; merged switcher cache staleness; warm-up timer; aggregate dedup/denominators; pinned disabled provider; layout title cache key; unavailable => dash not 0%; override cards inheriting errors/tokens; hosted submenu signatures; observers/monitors leaks; plan utilisation chart duplicate-key crash (all boundaries are whole seconds on one lattice); cost chart day keys (parse and display use same calendar); share card names (closed list of plan/model labels); storage breakdown; today's Jones icon and 30-day cost commits.

## Not covered
MenuBarLayout.swift and MenuBarLayoutEditor.swift in full, MenuBarLayoutConditionalEditor, ProviderSwitcherButtons, +MenuViewportRestore, most of PreferencesSpendDashboardPane, PreferencesDebug/Advanced/General/View, ShareStatsCardView/Renderer, UsageBreakdown chart in full, updates.md.

## A7-14 low/medium, upstream (NEW)
Unticking every source in Settings > Usage & Spend is a one-way door: PreferencesSpendDashboardPane.swift:459 shows the source checkboxes only when model.groups is non-empty, but groups are built from visible sources only (SpendDashboardModel.swift:308-347, 364). The hidden list is saved (SettingsStore+Defaults.swift:608-617) and the checkbox at :1136 is its only writer.
Trigger: hide the last source, or hide one and then lose the only other one (e.g. provider turned off).
Effect: "No local cost history yet", no checkboxes, survives relaunch; Overview spend uses the same hidden list. model.availableSources still has the sources (SpendDashboardModel.swift:304-306).
Proof: trace only. Fix (remove 1 condition): the filter view already hides itself when there are no sources (:1104).

## Updates (runs finished)
A7-13 proof ran: "now: Dec 25, 2026 | card says DATA THROUGH Dec 26, 2026 | with -1s: Dec 25, 2026" (same on both DST change days). Both new tests parse (exit 0) and pass swiftformat lint; NOT compiled or run.
Minor: UsageBreakdownChartMenuView.swift:318 picks service colours from String.hashValue, which Swift seeds per process, so colours change between launches and can collide. Upstream, trace only.
Leftover scratch binary n7/share/m (a delete was blocked by a safety check; not retried).
