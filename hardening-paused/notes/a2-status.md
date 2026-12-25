# A2 status at pause (effort=xhigh)

Paused on the coordinator's PAUSE message. Nothing committed, nothing pushed. Read together with n2/findings.md (A2-1, A2-1b, notes).

## Doing when paused
Prototyping the A2-1 fix; about to write its permanent regression tests in TestsLinux. The sweep of the area is unfinished.

## Worktree state (/tmp/claude-0/s/709415252679/scratchpad/wt/a2, detached at origin/main fd0f4d69d, UNCOMMITTED)
- MODIFIED `Sources/CodexBarCore/Providers/Claude/ClaudeStatusProbe.swift`: PROTOTYPE fix for A2-1, not reviewed or disproved by another agent.
- UNTRACKED `TestsLinux/ZZScratchResetTests.swift`: SCRATCH dump program, not a real test (asserts nothing). Delete it; do not ship it.
- Ignored scratch in `.build/`: tzcli.sh, tzcost.sh, tzcost_b.sh, tzcost2.sh, e2e.sh, fakeclaude, reset_old.txt, reset_new.txt.

## Findings with evidence not yet in findings.md
### A2-1: prototype fix and results
Reset text is parsed as wall-clock fields in GMT with a fixed GMT Gregorian calendar, then resolved by the existing target-zone `Calendar` code. The formatter never sees an outside zone, and the right zone is still used.
- 6000 pseudo-random reset lines (11 zone spellings, 7 text shapes, TZ=America/New_York, full tz image): old and new output identical.
- Stock Ubuntu 24.04 image (no tzdata-legacy): ClaudeCLI* and CLIOutputParserPropertyTests, 44 tests pass; CLIOutputParserPropertyTests crashed there before the change.
- End to end there, fake `claude` printing `(Asia/Calcutta)`: rc=0, "Session: 83% left", "Weekly: 96% left", resets shown. Before: "Signal 4 ... Program crashed".
- Full tz image: 45 tests in 5 suites pass (includes the scratch one).
- NOT run: `make test`, `make check`, any macOS build or test.

### A2-2 (low, new; fixed by the same prototype)
A yearless reset that falls inside a clock change of the year 2000 loses its reset time, because the text is parsed against default date 2000-01-01 in the target zone. `ClaudeStatusProbe.parseResetDate`, original lines 931-1011.
- Before: `Resets Apr 2, 2:30am (America/New_York)`, `Resets Apr 2, 2am (America/New_York)`, `Resets Mar 26 at 1:30am (Europe/London)`, `Resets Mar 26, 2:15am (Europe/Berlin)` all return nil (now = 2026-03-30).
- After: 2026-04-02 06:30Z, 2026-04-02 06:00Z, 2027-03-26 01:30Z, 2027-03-26 01:15Z.
- Fails before the fix even with full tzdata, so it can be the regression test. Shown on Linux only; macOS expected the same, not run.

### A2-1b: more proof
- No zoneinfo directory, TZ=America/New_York: `cost --provider claude` rc=132 at CostUsageModels.swift:1242; `cost --provider both --format json` rc=132 same line; `cards --brief` rc=132 at CLICardsBriefRenderer.swift:584. `cards`, `usage`, `sessions`, `dashboard` rc=0.
- `cost --provider codex` rc=0 proves nothing: my synthetic Codex logs were not picked up (0 tokens, no conversations). CLICostCommand.swift:260 and CodexStatusProbe.swift:199 have the same pattern but their crash is NOT proven.
- Blame: those CLI and cost lines are mostly upstream; CodexStatusProbe.swift:185-202 is MJones.
- Fix not designed to completion. Ideas, both untested: (a) at Linux CLI bootstrap (CLIEntry.configureLinuxTimeZoneIfNeeded) prime the CoreFoundation cache for a TZ name with no file; (b) parse day strings in GMT and read fields with Calendar, plus a formatter-safe zone for the display sites. A fixed current offset is wrong for parsing days across a DST change.

## Candidates, NOT proven (code reading only)
- C1 ClaudeWebAPIFetcher.swift:258 `hasUsableUsage` counts any `extraUsageCost`. A $0 prepaid balance creates one (:698 via applyingPrepaidBalance(to: nil)), so an organization with no quota looks usable and the other organizations are not tried (:426). Jones commit cbe18ee2a. Existing fallback tests answer prepaid with 404/429/403, never a 200 with 0. Real spend must still stop the fallback (existing test). Web fetch path; no test written.
- C2 web Sonnet/Opus window uses the all-models weekly reset (ClaudeUsageFetcher.swift:1270-1276). Probably upstream, minor.
- C3 ClaudeCLIRateLimitGate keeps one key for all accounts. Blame: kiranmagic7 (upstream). Effect not checked.
- C4 makeSnapshot drops providerCost when quota windows exist (ClaudeUsageFetcher.swift:1405). Intent not checked.
- C5 Opus ignored when the Sonnet object exists with null utilization (:1100, web :800). Upstream edge.
- C6 performance: ClaudeCLIScreen.render regex and repeated renders, ISO formatter per call, trustFolderRegex on long blank runs. NOT measured.
- C7 JonesCodeProviderDiscovery.discover() re-reads settings.json on every call; a half-written file gives empty profiles for one refresh. NOT measured.
- C9 ClaudeSwapListParser.parseWindow: JSON null for fiveHour/sevenDay/resetsAt is NSNull, so it throws and rejects the whole list. Not known whether claude-swap emits null. Upstream code.

## Ruled out / read since findings.md
- Read end to end, nothing else found: ClaudeSwap/** (5 files), ClaudeAccountProfile, ClaudeProbeSessionArtifactCleaner, ClaudeConfigPaths, ClaudeDesktopProjectsLocator, ClaudePlan, ClaudeUsageFetcher+DelegatedRefreshMessages.
- Web organization fallback: 5 s limit, 429 stops, Cloudflare terminal, cancellation passes through; covered by ClaudeWebOrganizationFallbackTests (read, macOS only, not run).

## Not covered
UsageFetcher.swift after line 140 (mostly upstream), ClaudeAdminAPI* (3 files), bodies of ClaudeCLIScreenTests, ClaudeCLIUsagePanelTests, ProviderPayloadCorpusTests.

## Next steps
1. Have another agent try to disprove A2-1/A2-2 and the prototype.
2. Add permanent tests in TestsLinux (and the macOS match): the four A2-2 lines, and Asia/Calcutta giving the same instant as Asia/Kolkata. Delete ZZScratchResetTests.swift. Run `make check` and `make test`.
3. Choose the A2-1b fix with the owner of the CLI/cost files.
4. Prove or drop C1 first, then C3, C4, C6, C7, C9; read the files under Not covered; then send the report in the brief's format.

No SECURITY-PRIVATE items.
