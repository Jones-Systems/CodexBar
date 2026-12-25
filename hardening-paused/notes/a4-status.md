# A4 status at pause (2026-12-25), base fd0f4d69d

## What I was doing
Second task: try to disprove A9's CI and tooling findings. No fixes. Stopped part-way on the owner's pause order.
First task (Codex accounts, sign-in, usage sweep) is finished and reported. Details: n4/findings.md; unapplied candidate n4/a4-1-candidate.patch.
Nothing is committed or pushed by me. Worktree wt/a4 has no source changes.

## Verdicts so far
### A9-13, 34 CLIEntryTests run in no CI job: CONFIRMED
- Scripts/ci_swift_test_by_suite.py:961-972 skips the suite on macOS CI. Package.swift declares CodexBarTests only inside `#if os(macOS)`, so Linux never compiles it.
- Run 51736440082: both shards log "Skipping macOS CI-only suites: CodexBarTests.CLIEntryTests"; the Linux x64 job log never mentions it.
- The comment "Linux CI still runs it" was already false when added (53db57a3d, 2026-05-11). The skip was deliberate, for a SwiftPM hang on the Intel runner; the runner is now macos-26-arm64.
- Copied into TestsLinux in my worktree: 34 of 34 pass in 0.79 s. Two changes were needed: the executable path is Bundle.main.bundleURL + name (the macOS helper is one folder off on Linux, 9 failures), and /bin/bash replaces /bin/zsh.
- A9's suggested /bin/sh is wrong where sh is dash: `exec -a` is not found, 1 test fails.
- Fix: moving to TestsLinux works and needs no file from PR #141, whose patch does not touch the skip code. CodexBarLinuxTests also runs on the macOS shards and the skip matches only CodexBarTests.*, so the suite would run there too. Whether the old hang comes back there is untested.
- Working copy: n4/clientry/ (removed from the worktree).

### A9-1, SwiftFormat only checked in the macOS build job: finding CONFIRMED, fix PARTLY (not settled)
- Scripts/lint.sh lint-linux omits it; ci.yml:300 installs it on the macOS producer and reports it after the build.
- No stated reason found for keeping it off Linux. 5e38f6beb (#1646) only says to keep app locale checks on macOS. docs/ci-test-build-handoff.md:17 explains why it runs beside the build, not why it is macOS-only. docs/work-notes/slim-codex-claude-product.md:324-329 records an earlier failure that Linux lint missed.
- A grep for lint-linux, lint-macos, install_lint_tools, run_swiftformat and lint-tools-v1 finds no test that pins this text.
- The cache key hashes only install_lint_tools.sh, so A9's key bump is needed or the tool downloads every run.
- Risk: A9's full Linux run (n9/fmt.log, loaded machine, 159 s) ended with "wrap rule timed out" and "enumNamespaces rule timed out", which would fail lint. Alone, those two files pass in 15.8 s and 1.8 s. macOS CI takes 118-121 s with no timeout. The lint job now takes about 31-40 s.

### A9-3, fake Claude scripts ignore /exit: mechanism CONFIRMED, per-script review half done
- 7e7361c89 (2026-12-24) added exitGrace = 3 (TTYCommandRunner.swift:390). ClaudeCLISession.cleanup() sends /exit, waits up to 3 s, then SIGTERM.
- Read so far in ClaudeCLISessionTests.swift: the watchdog script (:216) and makeEnvironmentEchoingClaudeCLI (:486) have no /exit branch. The watchdog test asserts nothing about exit, so a branch looks safe. The callers of the :486 helper are not read yet.
- startExitFixture (:419) handles /exit on purpose; leave it. The checks at :376 and :398, and ClaudeCLIAuthStatusProbeTests.swift:106, measure the grace period itself, so that wait is the point.
- Not read: TTYIntegrationTests, ClaudeDirectUsageFallbackTests, ClaudeCLISleepInhibitorTests. The 100 s total is not checked.

## Not started (no verdict)
A9-4, A9-2, A9-12, A9-5, A9-6, A9-7. Only A9's own notes were read.

## Half done
- A repeat of the full SwiftFormat run on Linux, to see whether the rule timeouts recur, was stopped at the pause. Any output is copied below; do not treat it as a result unless it shows a completed run.

## Next steps, only after the owner says to resume
1. Repeat full SwiftFormat on Linux with the machine quiet, then settle the A9-1 fix.
2. Finish A9-3 script by script, starting with the callers of the :486 helper.
3. A9-4 (`--check-apply`), A9-2, then the quick checks A9-12, A9-5, A9-6, A9-7.
4. Report verdicts to the lead.

## SwiftFormat repeat output at the pause
 08:00:30 up 35 min,  0 user,  load average: 3.02, 9.46, 8.58
