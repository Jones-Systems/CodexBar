# A9 findings (CI, test tooling, lint, scripts, docs). effort=xhigh. Worktree wt/a9, base fd0f4d69d. Nothing committed.

## A9-1 medium: SwiftFormat is only checked inside the macOS build job
- file: Scripts/lint.sh lint-linux case (~474-480) omits swiftformat; .github/workflows/ci.yml:300 installs it and :329-350 reports it after "Build and export".
- trigger: any PR with one formatting slip. lint job green in ~35 s; failure shown only after macOS queue + full build; both shards skipped, whole macOS run wasted.
- proof (failed runs, 2026-12-24/25): 4 of the last 9 failed PR runs had SwiftFormat errors, 1 file each:
  51694137243 (docComments; build succeeded, only format failed): created 00:28:54, failure step 00:53:05 = 24 min; lint job done 00:29:32
  51685710828 (indent; only format failed): 23:23:12 -> 23:39:24 = 16 min; lint done 23:23:45
  51693181098 (numberFormatting; build failed too); 51682116598 (wrapFunctionBodies; build failed too)
- install_lint_tools.sh already pins SHA-256 for swiftformat linux x86_64/arm64 0.61.1.
- fix: lint.sh lint-linux: add swiftformat to ensure_lint_tools + "swiftformat:run_swiftformat_lint_installed"; ci.yml lint install step add swiftformat (cache key check). ~4 lines. Keep macOS check.
- PENDING: Linux run time (task bzjf9cwcn).

## A9-2 medium: shard weights stale (Scripts/test_shard_weights.json, recorded 2026-12-14 from run 49219080797)
- predicts 161.7/162.1 s; medians over 7 shard logs under current packing 161.8 vs 275.7 s; re-recorded weights would pack 219.7/217.9 (~56 s off slowest shard).
- real "Execution seconds": run 51707684555 195.7 vs 312.3; run 51736440082 303.3 vs 209.7. 696 selections/29 groups, 24 unrecorded.
- shards reach 398-402 s > 390 s budget.
- fix: re-record JSON + constants in Scripts/test_ci_shard_weights.py. Do after A9-3 if that is fixed. My extraction missed 41 selections (medians from regex); use ci_swift_test_campaign helpers.

## A9-3 medium (tests outside my files): suites slowed after PR #113 claude-graceful-exit
- TTYCommandRunner.exitGrace=3 (Sources/CodexBarCore/Host/PTY/TTYCommandRunner.swift:390); ClaudeCLISession.swift:717 sends /exit and waits. Fakes ignoring /exit pay full wait.
- median vs recorded ms: ClaudeCLISleepInhibitorTests 38730 (new); ClaudeCLISessionTests 37804 vs 1916; TTYIntegrationTests 17472 vs 4163; ClaudeDirectUsageFallbackTests 13835 vs 903; ClaudeCLIAuthStatusProbeTests 8349 vs 19; ClaudeOAuthRefreshSaveLinuxTests 12243 (new); CodexOAuthExpiryPipelineTests 4061 vs 118; TestFixtureScratchTests 3937 vs 13.
- confirmed only: first ClaudeCLISleepInhibitorTests script has no /exit case. TO CONFIRM for others.

## A9-4 medium/low: mutation probe 04 has not applied since 42cc40192 (2026-12-16), so every full `--run` stops before testing anything
- file: Scripts/mutation-probes/04-claude-cli-weekly-only-admission.patch; source ClaudeStatusProbe.swift guard now `windows.contains(where: { $0.percentLeft != nil }) || providerCost != nil` (rewritten 42cc40192, again 108728959).
- proof: run_mutation_probes.py --check-apply -> "FAIL 04-... patch does not apply", "10/11 probes apply to HEAD", rc=1. main(): `if failures or args.check_apply: return 1` so --run without --probe exits before any mutant.
- why unnoticed: lint runs only test_run_mutation_probes.py (synthetic repo), never --check-apply.
- fix: update the probe hunk (mutant `guard session?.percentLeft != nil else {`), add --check-apply to lint mutation_probe_runner check (~0.3 s). PENDING: mutant killed? (task bwnfhquwb, n9/probe.log)

## A9-5 low: `make test-tty` crashes / `make test-live` tests nothing
- Makefile:37 runs swift test through build_jobs.py, not test.sh. TTYIntegrationTests uses TestFixtureScratch.root (lines 85,119,172,200) -> fatalError when CODEXBAR_TEST_WORKSPACE_ROOT / CODEXBAR_TEST_SCRATCH_PARENT unset (Sources/CodexBarCore/TestFixtureScratch.swift:32). Since ecdb8643b (2026-10-17).
- proof: `build_jobs.py -- env` shows neither variable; `test.sh --command env` shows both. PENDING runtime crash proof on Linux suite (probe.log "no fixture env").
- fix: Makefile:37 -> ./Scripts/test.sh --command swift test --filter TTYIntegrationTests (1 line).
- Makefile:40 test-live: LiveAccountTests' only test is `.disabled(...)` unconditionally -> LIVE_TEST=1 never runs it; passes with 0 tests run. Upstream (8dfcaf7b3). Report only.

## A9-6 low: path-gate gap
- Tests/CodexBarTests/Fixtures/Scripts/exec-trampoline.sh used by TestsLinux/FakeExecutableSupport.swift but classified macOS-only -> change skips both Linux jobs.
- fix: add the prefix to portable_test_prefixes in Scripts/ci_path_gate.sh + assert_linux_gate true case.

## A9-7 low: checks nobody runs
- test_caam_retirement.py, check_observability_locales.py + test, test_ci_macos_warm_inputs.py: no lint function/workflow. All pass now, ~0.2 s total. Fix: add to a fast lint group.

## A9-8 low/medium docs: `make check` cannot pass on Linux
- check_cli_installer rc=1 "requires macOS AppleScript"; check_app_locales rc=1 `spawnSync plutil ENOENT`. AGENTS.md tells agents to run make check; `Scripts/lint.sh lint-linux` exists but is not mentioned in AGENTS.md or DEVELOPMENT.md. Fix: one sentence.
- also swiftlint in this container needs libsourcekitdInProc (rc=132 crash) - environment only.

## A9-9 low docs (verified by hand)
- docs/DEVELOPMENT.md:681 "groups of four": CI uses 24 per group, 3 groups per process; test.sh default 12.
- docs/DEVELOPMENT.md:825,832 `defaults write com.steipete.codexbar debugMainThreadHangWatchdog`: code reads UserDefaults.standard (MainThreadHangWatchdog.swift:45); Jones app domain is com.jonessystems.codexbar -> command has no effect on it.
- docs/DEVELOPMENT.md:280-288 "Add a New Provider" steps 3 and 5 (register in ProviderDescriptor.swift; exhaustive switch in ProviderImplementationRegistry.swift): neither exists; both read generated manifests. docs/provider.md has the right steps (Scripts/regenerate-provider-manifests.sh).
- docs/DEVELOPMENT.md:751-752 bare swiftformat/swiftlint vs pinned `make format`/`make check`.
- docs/DEVELOPMENT.md "Cookies Not Refreshing"/"category:augment": Augment provider removed (0 hits in Sources).
- docs/keychain-prompts.md:96 mdfind looks only for com.steipete.codexbar; misses the Jones app.
- docs/cli.md: --antigravity-plan-debug does not exist; examples use removed providers (copilot, moonshot, opencodego); omits sessions and diagnose.
- docs/provider.md:112-120 names KeychainAPI, BrowserCookieAPI, PTYAPI, HTTPAPI etc: not in repo.
- docs/plugins.md: broken link ../Sources/CodexBarCore/Resources/Plugins/codexbar-plugin.d.ts (plugins removed).
- .agents/skills/release-codexbar/SKILL.md:71 CODEXBAR_WIDGET_METADATA_TIMEOUT_SECONDS unused by any script. qa-test skill examples use removed providers.
- not wrong: subsystem:com.steipete.codexbar is hard-coded in CodexbarApp.swift:56.

## A9-10 low: SwiftLint/SwiftFormat skip TestsLinux; check_shell_scripts skips bin/, .agents/**, Scripts/cloudkit/*.sh. Violations not yet counted.

## A9-11 owner decision: main push runs cancelled by newer pushes (ci.yml:56)
- ~30 of last ~70 main push runs cancelled; AGENTS.md asks only to cancel superseded PR runs. Main failed at b8a83f1d5 (12-24 22:47Z), no verified run until 5c538b336 (12-25 03:06Z). test_swift_test_evidence.py:225,:1081 pin the string.

## A9-12 low: build_jobs.py admission(): signal between os.write(record) and the `try:` leaves a fence although nothing was started (narrow window around os.fsync). Fix: move the write inside the try. UNPROVEN, needs a test.

## Ruled out
aggregate logic in ci_verify_test_jobs.sh; nightly dedupe; empty/unavailable diff selects all; docs provider-ids/README links covered; cache prune logic; workflow IDs 388934113/393361424; lint tool pins; mtime replay binding and fail-closed paths (ci_macos_input_mtimes.py read in full); .md links and anchors in AGENTS.md/README/docs/.agents all resolve except docs/plugins.md; upstream-monitor.yml disabled_manually; recurring macOS flakes already fixed at HEAD: ClaudeCLISleepInhibitorTests:302 (6560e8ba9), MainThreadHangWatchdogTests:104 (fc2c8aabf), ClaudeWatchdogTests:172 (9b066697b).

### A9-3 update (07:50Z): cause confirmed by reading each fake script
- no /exit branch: ClaudeCLISessionTests.swift:216, :486; TTYIntegrationTests.swift:177, :205, :230; ClaudeDirectUsageFallbackTests.swift:280 (helper, scriptBody); ClaudeCLISleepInhibitorTests.swift:19,:104,:180,:262. Only ClaudeCLISessionTests.swift:419 handles it (on purpose).
- per-test medians, 7 CI logs: profile environment launches 13.84 s; passive captures release only caffeinate 12.50; passive capture intermediate launcher 11.53; watchdog launch keeps 11.46; TTY keepalive relaunches 9.53; session reset escaped descendant 8.72; direct usage timeout 7.22; cli source falls back 6.63; overlapping profile captures 6.42; reaps watchdog child group 6.05; TTY waits for values 4.46; TTY subscription notice 3.47.
- safe to change (unresponsiveness is not the point): Session :216,:486; TTY :177,:205,:230; DirectUsage scripts. Keep :104 and :262 (trap '' TERM is the point). :19/:180 need the author's judgement.
- each reset costs exitGrace 3 s (+ up to 1 s TERM). Real `claude` exits on /exit, so product behaviour is right; only the fakes are slow.
- macOS-only target: cannot be run here.

### A9-12 update: PROVEN (n9/fence.py)
- Scripts/build_jobs.py admission(): os.write(record)+os.fsync happen before the `try:`. SIGTERM/Ctrl-C (cancel() raises SystemExit) or an OSError there -> output: "child started: False record: {"state": "in-progress", ...}" then "next build refused: unreconciled compiler execution". All later local builds in all worktrees refuse until manual reconciliation.
- window is milliseconds (one fsync), so low. Fix: move write+fsync inside the existing try (3 lines moved) + one test in test_build_jobs.py. Local macOS only.
- StoreStress: symbols it names all still exist in CodexBarCore (grep only, not compiled). Scripts/cloudkit/deploy_schema.sh targets the upstream team's container; iCloud product removed here; referenced only by docs/RELEASING.md:118 (A6 area). Report only.

### A9-10 update
- `swiftformat TestsLinux --lint`: 64 violations (33 swiftTestingTestCaseNames, 16 indent, 4 hoistAwait, 3 redundantSwiftTestingSuite, 2 sortImports ...). Including it in the gate means reformatting those files: report only.
- unlinted shell scripts (.agents/skills/qa-test/scripts/live_provider_matrix.sh, Scripts/cloudkit/deploy_schema.sh, bin/docs-list, bin/install-codexbar-cli.sh) all pass `bash -n`.
- ci_swift_test_artifact.py read in full: integrity, budget, path, symlink and OS-skew checks all fail closed; no defect found.

### A9-1 update
- SwiftFormat time: macOS runner 81-146 s (10 CI logs, "SwiftFormat completed in"), running beside the build on the same runner. Linux here (4 cores, heavily loaded): did not finish in 110 s real / 148 s CPU. So the lint job would grow from ~35 s to an estimated 1.5-2.5 min; still < 390 s, and still 10+ min earlier than now. Full clean run at HEAD queued (n9/fmt.log).
- Linux binary reproduces the real CI failure: fd835c0ec:Tests/CodexBarTests/ClaudeWebOrganizationFallbackTests.swift -> same rules/lines as job 159760134419 (preferCountWhere :63, wrapFunctionBodies :233-235, blankLinesBetweenScopes :235), 0.6 s.
- fix needs the lint cache key bumped (key hashes only install_lint_tools.sh; an exact hit without swiftformat would re-download every run and never save).
- option B: move it off macOS entirely (frees 80-146 s of the producer's CPU during the over-budget build; gain unmeasured). Needs docs/ci-test-build-handoff.md:17, which PR #141 changes. So: add on Linux now, consider the move after #141.

### A9-5 update: crash PROVEN on Linux with a suite that uses the same fixture root
- `swift test --skip-build --filter CredentialFileWriterTests` without the two variables -> "TestFixtureScratch.swift:31: Fatal error: ... missing or invalid CODEXBAR_TEST_WORKSPACE_ROOT", exit signal 4. `make test-tty` sets neither.

## A9-13 (checking) CLIEntryTests runs in no CI job
- Scripts/ci_swift_test_by_suite.py:961-972 (PR #141's file: report, do not edit) skips CodexBarTests.CLIEntryTests on GitHub macOS; comment claims Linux still runs it.

### A9-13 CONFIRMED (medium/high): 34 CLIEntryTests tests run in no CI job
- CLIEntryTests is in target CodexBarTests, which Package.swift defines only inside `#if os(macOS)` (~:196-255). GitHub macOS shards skip it (ci_swift_test_by_suite.py:967; also ci_swift_test_campaign.py:495, same exclusion in the campaign inventory).
- CI proof: run 51736440082/51707684555 shard logs: discovery lists 34 CLIEntryTests IDs of 6843; "in selection: False"; "Skipping macOS CI-only suites: CodexBarTests.CLIEntryTests". Linux jobs 159938816727/159938816782: 0 mentions, 310 tests in 46 suites.
- comment says "Linux CI still runs it in the full Swift test lane" = false; reason given (hang on the Intel macOS runner, May 2026) no longer applies: runners are ARM64.
- impact: argv defaults, dashboard command/atomic write, version lookup, exit codes, source/timeout parsing can break with green required checks.
- checking whether they pass today on Linux (temporary copy into TestsLinux).

### A9-4 update: fix VALIDATED on Linux (n9/probe.log)
- baseline ProviderPayloadCorpusTests: 3 tests passed. With mutant `guard session?.percentLeft != nil else {`: compiles, fails with 4 issues (cli-usage-weekly-only etc.) -> killed. Source restored after.
- Sharding lint check timing: sub-suites 74 tests 0.47 s, 10 tests 0.01 s, 95 tests 6.6 s here; not a cost worth touching.

### A9-13 update: suite is healthy today (n9/cli.log)
- temporary copy compiled into the Linux target at fd0f4d69d: "Executed 34 tests, with 2 failures" in 0.64 s; both failures are one test (test_cliVersionFindsAdjacentVersionWhenInvokedViaRelativePathAndSymlink) because the container has no /bin/zsh. 33/34 pass. No hidden regression, only missing protection. Copy removed.
- AGENTS.md: "All other CLI coverage ... remain normal" (only 4 CLI suites are full-only; CLIEntryTests is not one).
- PR #141 edits ci_swift_test_by_suite.py but not this function.
- fix options: (a) after #141, drop the exclusion (ci_swift_test_by_suite.py:961-972, ci_swift_test_campaign.py:495, test_ci_shard_weights.py:46, test_swift_test_evidence.py:584/657); the PR's own CI run is the proof, risk = old hang returns, bounded by the 360 s group watchdog. (b) now, without touching #141 files: move/share the suite with TestsLinux (needs a Linux TestBuildProducts path and /bin/sh instead of /bin/zsh).
- every other Swift test file is compiled by a target; the 4 full-only suites are documented.

## A9-14 low: Scripts/test_fixture_scratch_parent.py can no longer pass
- line 692 asserts b"30 checks passed"; Scripts/test_jones_identity_overlay.sh now prints "55 checks passed" (grew in 9dac0dcce / 2169f2bbe, 2026-10-22). Proof: run with a parent inside the worktree -> AssertionError at :692. docs/jones/LAPTOP-HANDOFF.md:394 tells the laptop agent to run it. No lint/CI runs it, so nobody noticed.
- fix: 1 line (match `rb"identity overlay: \d+ checks passed"` or 55).
- test_fixture_process_ownership.py: 38 tests pass (0.1 s, no --live).
- qa-test skill: edits/reads ~/.codexbar/config.json only (new installs use ~/.config/codexbar/config.json); uses `pkill -x CodexBar || pkill -f`, which would also hit the installed Jones app and contradicts AGENTS.md ("Do not use broad process-killing wrappers"); jq redaction covers all current secret fields.
- product docs clean: architecture, providers, claude, dashboard-api, status, widgets, ISSUE_LABELING, repository-size (name check).

### A9-2 CORRECTION (supersedes the 161.8/275.7 and ~56 s numbers above)
- n9/record.py matches every selection in 14 shard logs (7 runs, 0 unmatched; 2 lint logs with fake names excluded). Inventory 698, 30 groups.
- packing with checked-in weights: 292.3/193.7 s; with re-recorded medians: 243.5/242.6 s -> model says -49 s on the slowest shard.
- real "Execution seconds" in the same 7 runs, slower vs faster shard: 312.3/195.7, 286.7/210.8, 259.0/196.1, 298.3/241.7, 303.3/209.7, 244.4/237.8, 310.4/217.3. Mean slowest 287.8, mean half-total 251.7 -> realistic gain ~36 s.
- if the 3 suites in A9-3 return to their recorded cost and weights follow: 212.1/211.8 s (model), i.e. ~75-80 s off the slowest shard for both fixes together.
- candidate file ready: n9/weights.candidate.json (not applied; re-record after A9-3).

### A9-1 CORRECTION: do NOT put the full SwiftFormat run in the Linux lint job
- full run at HEAD on Linux FAILED: "error: wrap rule timed out in .../ProviderArchitectureGatekeeperTests.swift", "error: enumNamespaces rule timed out in .../Providers.swift"; 159 s real, 392 s CPU (loaded 4-core box). Both files pass alone (15.8 s, 1.8 s). No --timeout option in 0.61.1. It could make a required check flaky.
- safe version: in the lint job, on pull_request only, check just the changed files: fetch-depth 2 + install swiftformat + `git diff --name-only --diff-filter=d -z HEAD^1 HEAD -- 'Sources/*.swift' 'Tests/*.swift' | xargs -0 -r .build/lint-tools/bin/swiftformat --lint`. Last 14 merges changed 0-97 Swift files; the 97-file one: 13.8 s, 0 violations, no timeouts. Keep the full macOS check as the authority. ~8 lines of ci.yml, plus the lint-tools cache key bump.
- main push runs, last 70: 31 success, 27 cancelled, 12 failed.
