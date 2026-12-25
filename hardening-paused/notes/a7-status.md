# A7 status at PAUSE (owner M Jones), 2026-12-25

## What I was doing
Second task: try to disprove A6-1, A4-1, A4-2, A4-5. Read-only. First task (area sweep) is finished and reported: n7/findings.md.

## Verdicts so far
### A6-1: PARTLY (complete; same notes in n7/verdicts.md)
- Defect in the code is real. JonesManagedCodexHomeRetention.swift:27 and JonesCodexFleetPromotionAdmission.swift:10-13 turn both `.unavailable` and `.missing` into "no fleet". The only other deletion check, validateManagedHomeForDeletion (ManagedCodexAccountService.swift:79-86), just checks the path is under the managed root.
- Trigger is very unlikely on the owner's Mac. It needs a fleet alias home (or its auth.json) to be a symlink into managed-codex-homes. Nothing in this repo creates one, and docs/engineering-specs/system-account-switching.md records that symlinks were ruled out at the inspected five auth paths. That inspection is from Oct 2026; I cannot see the current state. An alias also listed in Jones Code stays protected (JonesManagedCodexHomeRetention.swift:28).
- The binding is written by the Jones-Systems/host-tooling installer (docs/engineering-specs/fleet-auth-discovery.md:33). It can plausibly become unreadable to us: the Codex parser rejects unknown keys (CodexFleetProfileDiscovery.swift:40-49, 65-74) and any provider other than codex/claude (:64-65). The Claude parser accepts extra keys.
- Fix n6/a6-1.patch: no leak for an owner with no binding file (proved: missing -> retains=false). But a symlinked `~/.local` gives `unavailable` with NO fleet installed, so homes are kept (proved in Linux: n7/ret/out.txt, program n7/ret/main.swift). While unavailable, the patch also keeps the new home of a cancelled or failed login (ManagedCodexAccountService.swift:345), which nothing can reference and which may hold login tokens. So "cost: an orphaned directory" understates it.
- Better fix to consider (idea only, not written or tested): when the binding is unavailable, use the directories actually under `~/.codex-t3/` as the protected homes, since the schema fixes that location (CodexFleetProfileDiscovery.swift:79). Must stay off under tests. At minimum, exempt the fresh login home from the retain rule.

### A4-1: no verdict yet, leaning CONFIRMED
- Read: CodexProviderDescriptor.swift:648-686 and :838-843. Launch needs source Auto, no codexWorkspaceID, includeCredits, balance 0, no limit, no reset credits. No cache or cooldown inside this function; the CLI strategy below it is NOT checked.
- A payload with balance null and no limit makes credits nil (:563-565), so no launch. The prolite fixture (CodexUsageFetcherFallbackTests.swift:296, "0E-10") would launch. Whether today's real personal-plan payloads carry a balance is NOT checked.
- For the fix: CodexSpendControlsMonthlyUsageGate (CodexSpendControlsMonthlyUsage.swift:139-151) already treats guest/free/go/plus/pro as having no monthly limit. History (516615424, 105a808a4, d2ef26296) is about Enterprise/EDU/Business. I found no evidence of a personal plan with a CLI-only limit, but did not finish looking.
- Patch side effect: prolite also stops using the spend-controls request (was `.unknown` -> allowed).

### A4-2 and A4-5: NOT started. Only A4's notes read.

## Half done
- No code edits for this task. Worktree wt/a7 has only my two uncommitted proof tests from task 1, NOT compiled or run (macOS only): Tests/CodexBarTests/OverviewFleetAccountsTests.swift (A7-1), Tests/CodexBarTests/SpendDashboardModelTests.swift (A7-13).
- Leftover scratch: n7/ret/, n7/share/m.
- My one container this session ran with --rm and its program finished. Nothing else started.

## Next steps when resumed
1. A4-1: check CodexCLIUsageStrategy/app-server launch path for a cooldown, default settings (Auto, optional credits, stacked layout), CodexProviderDescriptor.swift:420-556, real payload shape, CodexBaselineCharacterizationTests.swift:97 (stub "pro" plan with a limit).
2. A4-2: CodexSettingsStore.swift:266-303 and UsageStore+TokenAccounts.swift:833-839. The latter is in open PR #97: do not edit.
3. A4-5: UsageStore.swift:759, UsageStore+CodexRefresh.swift:187, UsageStore+TokenAccounts.swift:1394-1407. #97 also changes UsageStore.swift.
4. Finish n7/verdicts.md and report through SubagentHandback.
