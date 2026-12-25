# Hardening sweep: status at the pause

Task cloud-09576f33, group `codexbar`. M Jones paused the work on 2026-12-25 at about 08:01 UTC, partway through the first sweep.
**This branch is unfinished work. Don't merge it.** No pull request was opened.

- Branch: `cloud/harden-20261225-codexbar-paused`, started from `main` at `fd0f4d69d`.
- All nine sub-agents have stopped. Every agent, the lead included, ran at effort `xhigh`.
- Two small fixes are complete, both in tooling. No fix to the app or the command line tool is finished.
- Two of the new Linux tests fail on purpose, because their fix isn't applied yet.
- The branch as a whole was not built or tested. Nothing was run on a Mac.
- Notes that shouldn't be public were left out. They are only in the lead's reply to the owner.

## What is on this branch

| Commit subject | State |
| --- | --- |
| Repair the weekly-only mutation probe and check that probes apply | Done. The lint check failed before (10 of 11 probes applied) and passes now (11 of 11). |
| Leave no build fence when a build is cancelled before it starts | Done. The new test failed before the fix; the 62 build tests pass on Linux. |
| Unfinished: run make test-tty through the test runner | The one-line edit is complete. The real terminal tests need a Mac. |
| Unfinished: read Claude reset times without a time zone file | Prototype for A2-1 and A2-2. Not cross-checked, no permanent test. |
| Unfinished: tests that fail until four paused fixes are applied | Tests for A1-1, A1-2, A7-1 and A7-13. The two Mac tests were never compiled. |
| This status, with notes, patches and scratch programs | In `hardening-paused/`. |

`hardening-paused/patches/` holds fixes that are **not applied**:

| Patch | For | Tested so far |
| --- | --- | --- |
| `a1-proposed.patch` | A1-1, A1-2 | Both new tests and 78 Claude tests pass on Linux. |
| `a4-1-candidate.patch` | A4-1 | 237 Codex tests pass on Linux. |
| `a6-installer.patch` | A6-2, A6-5, A6-9 | All 79 installer tests pass. |
| `a6-1.patch` | A6-1 | Don't apply as it is, see A6-1 below. |
| `a8-1.patch` | A8-1 | Only syntax-checked. |
| `a8-2-measurement-only.diff` | A8-2 | For timing only. Not safe to ship. |

## Findings

"Cross-check" means a different sub-agent tried to disprove the finding. Findings marked "none yet" still need that before a fix.
Evidence, exact steps and everything ruled out are in `hardening-paused/notes/`.

### High

- **A5-1: the Codex cost total freezes until midnight.** When a forked session's parent log is not on disk, `codexbar cost` keeps
  showing the old Codex report, and new usage in every other session is missing. `CostUsageScanner.swift:5988-5993, 6034`.
  - Evidence: the total stayed at 21,050 after 20,000 more tokens. A fresh cache gave the right 40,000.
  - Upstream code. Cross-check: none yet. No fix or test written. The effect in the app was not checked.
- **A2-1: the Linux command line tool crashes on some time zone names.** Claude can print a name such as `Asia/Calcutta` that stock
  Ubuntu 24.04 has no file for. `ClaudeStatusProbe.swift:1245, 1258`.
  - Evidence: signal 4 before. With the prototype the same command shows the right figures, and 6,000 generated reset lines give the
    same result as before.
  - Cross-check: started, no result.

### Medium

- **A2-1b: the same crash when the machine's own `TZ` has no file.** `cost --provider claude` and `cards --brief` exit with 132.
  `CostUsageModels.swift:1242, 1305`, `CLICardsBriefRenderer.swift:582-584`. No fix designed. Cross-check: started, no result.
- **A3-3: the Linux tool crashes when Codex isn't found and `/usr/bin/which` is missing.** `TTYCommandRunner.swift:1356-1357`.
  Reproduced: exit 132. The fix is one or two lines. Cross-check: started, no result.
- **A4-1: Codex is started once per personal-plan account on every refresh**, to look for a monthly limit that CodexBar's own plan check
  says those plans don't have. `CodexProviderDescriptor.swift:648-660, 838-843`.
  - Evidence: 12 launches for 4 accounts and 3 refreshes; 0 with the patch.
  - Cross-check: leaning confirmed. Open question: do real personal-plan replies carry the zero balance that triggers it?
- **A8-1: usage history files are rewritten on almost every refresh with nothing changed.** `UsageStore+PlanUtilization.swift:309-316,
  706-722`, `PlanUtilizationHistoryStore.swift:237-271`.
  - Evidence: a Linux simulation with 5 Codex and 3 Claude accounts and 60 days of history wrote up to 728 MB a day, and 86 MB with the
    proposed rule.
  - Cross-check: started, no result. It must settle whether anything is lost at quit, crash or sleep.
- **A1-1: one Claude profile's rate limit pauses the background checks of every other profile** read through the Claude tool.
  `ClaudeCLIRateLimitGate.swift:4`. The Linux test on this branch shows it. Cross-check: started, no result. It is inferred, not
  proven, that the real limit is per account.
- **A5-2: a day with a priced and an unpriced model shows a total with no notice**, and the JSON says `unpriced: 0`.
  `CostUsageModels.swift:472`. Reproduced. Cross-check: not started.
- **A7-1: Overview hides every account of a provider when the selected login fails.** `StatusItemController+Menu.swift:574`.
  Cross-check: confirmed by reading the code, but only when there is no cost figure on the card. Test
  `overviewFleetAccountRows(for:)` in the fix, not `overviewFleetAccounts(for:)`.
- **A9-1: 34 command line tests run in no CI job.** The Mac shards skip `CLIEntryTests`, and Linux never compiles it.
  `Scripts/ci_swift_test_by_suite.py:961-972`.
  - Cross-check: confirmed from CI logs. A copy in `TestsLinux` passes 34 of 34, and moving it there touches no file from #141. It
    needs `/bin/bash`, not `/bin/sh`.
- **A9-2: Claude command line tests got slower after #113**, because the fake Claude scripts ignore `/exit` and wait 3 seconds each
  time. Cross-check: cause confirmed, script-by-script review half done.
- **A9-3: the split of Mac tests between the two shards is out of date.** The slower shard averaged 288 s; an even split would be
  252 s. Cross-check: not started. Fix A9-2 first, then record the timings again.
- **A9-4: a formatting mistake shows up only after the Mac build**, 16 and 24 minutes in on two recent runs. Cross-check: confirmed.
  Running the full format check on Linux timed out on two rules, so the fix should check changed files only.
- **A9-5: a broken mutation probe stopped every full mutation run.** Fixed on this branch. Cross-check: not started.

### Low

- **A6-1: removing a managed Codex account can delete a login a fleet alias still uses**, if the fleet file exists but can't be read.
  `JonesManagedCodexHomeRetention.swift:27`. Cross-check: partly. The mistake is real, but it needs a linked folder that a past
  inspection didn't find. The patch would leave login folders behind, so it needs another approach (see the A7 notes).
- **A3-4:** a character split at the edge of a capture makes a complete Claude or Codex answer fail as "timed out". Reproduced with a
  fake tool. Cross-check: none yet.
- **A3-1, A3-2:** the app can miss an outside edit of its settings file and later overwrite it. `ConfigFileWatcher.swift`. From reading
  only. Cross-check: started, no result.
- **A8-2:** the spend view reads the same dates about five times per build on the main thread. Cross-check: provisionally partly
  confirmed; it runs less often than reported.
- **A4-2:** every stacked refresh rereads each account's login file once per account. Cross-check: not started.
- **A4-3:** a huge number in a Codex usage reply crashes the process. Reproduced; needs a malformed reply. Cross-check: none yet.
- **A5-3:** a warm Codex cost report takes about 3.1 s with 1,500 sessions. Measured; no fix tried.
- **A5-4:** the first scan of a fork of a fork is short, and says it is incomplete. The next real scan is right.
- **A2-2:** a reset time without a year is lost if it falls in a year-2000 clock change. The A2-1 prototype fixes it.
- **A1-2:** a login repair dated in the future blocks background repairs until the clock catches up. Cross-check: started, no result.
- **A7-13:** the shared usage image shows tomorrow's date. Cross-check: confirmed. Formatting with the cost calendar is the exact fix.
- **A7-14:** unticking every source in Usage & Spend hides the checkboxes. Cross-check: confirmed.
- **A7-2:** another Codex account's card uses the active account's learned pace. Opt-in setting. Cross-check: provisionally confirmed.
- **A7-3:** "Runs out in" freezes in the menu bar. Cross-check: leaning wrong as reported.
- **A6-2, A6-5, A6-9:** a second installer reports a stuck install instead of "busy", a corrupt link entry gives a traceback, and some
  installer guards have no test. Patch ready. Cross-check: none yet.
- **A6-3, A6-7, A6-8:** a cancelled first install can block later ones, `compile_and_run.sh` can remove another run's lock, and two
  documents are out of date. Report only.
- **A9-6 to A9-10:** `make test-tty`, the build fence, a CI path gap, checks nobody runs, and misleading documentation. The first two are
  on this branch; the other three are not started.

## For the owner to decide

- Pushes to `main` cancel the CI run of the push before: 27 of the last 70 runs were cancelled.
- Managed Codex accounts with a workspace never recover an expired login through the Codex tool, although the error message says so.
- One failed read of the managed account file switches the selection to the System account and saves that.
- A routine Codex login refresh drops that account's cached figures at the next refresh. A test requires this.
- The Debug button "rerun provider autodetect" does nothing. Making it work would overwrite which providers are switched on.
- Claude trend history may split when Claude Code renews a login. Not verified.
- The Antigravity quota disappears on the first failed refresh; other providers keep theirs.

## What each sub-agent was doing

| Agent | Area | State at the pause |
| --- | --- | --- |
| A1 | Claude sign-in and profiles | Sweep done. Cross-checking A8-2, A7-2, A5-2 and A5-1; the last two not started. |
| A2 | Claude and Antigravity usage | Sweep unfinished. Had just written the A2-1 prototype. |
| A3 | Processes, settings files, logging | Sweep unfinished. Was timing shell lookups on Linux; no result. |
| A4 | Codex accounts and usage | Sweep done. Cross-checking the CI findings; about a third done. |
| A5 | Cost scanning and command line tool | Sweep unfinished. Was tracing the cause of A5-1. |
| A6 | Updater, installer, release scripts | Sweep done. Cross-checking A7 and A8 findings; A8-1 not started. |
| A7 | Menu bar and settings | Sweep done. Cross-checking A6 and A4 findings; A4-2 and the double credits fetch not started. |
| A8 | Refresh, alerts, history, widgets | Sweep done. Cut off by the usage limit while cross-checking A2-1, A1-1, A1-2, A3-1 to A3-3; no result saved. |
| A9 | CI, tooling, documentation | Sweep done. Two of six low-risk fixes committed, a third edited. |

## Next steps, once told to resume

1. Resume the sub-agents from their notes; don't start them over. If this container is gone, `hardening-paused/tools/` has the shared
   brief and the scripts for the Linux build box. They use fixed scratch paths, and the box also needs this environment's
   certificate file.
2. Finish the sweeps of A2, A3 and A5, starting with A5-1.
3. Finish the cross-checks, first for A5-1, A2-1, A8-1, A4-1, A1-1 and A3-3.
4. Fix what is confirmed, each with a test that fails first. Delete the scratch files.
5. Open at most three pull requests from fresh `cloud/harden-20261225-codexbar-<topic>` branches: app and command line fixes, CI and
   test tooling, installer. Leave the files of #97 and #141 alone.
6. Sweep again on areas and failure types not yet covered.

The numbers in `notes/a9-findings.md` and `notes/a4-status.md` are A9's first ones. This file uses the final ones:

| Here | A9-1 | A9-2 | A9-3 | A9-4 | A9-5 | A9-6 | A9-7 | A9-8 | A9-9 | A9-10 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| First notes | A9-13 | A9-3 | A9-2 | A9-1 | A9-4 | A9-5 | A9-12 | A9-6 | A9-7 | A9-8, A9-9 |
