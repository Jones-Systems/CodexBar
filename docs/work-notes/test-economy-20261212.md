# Work Note — Test Economy & Execution Speedup (2026-12-12)

<!-- codex-section:begin id="worknote.codexbar-test-economy-20261212#ctx.artifact-header.001" -->
Artifact Type: `work-note`

Artifact ID: `worknote.codexbar-test-economy-20261212`

Purpose: Record verified before/after CI measurements, PR merge receipts, survivor-coverage evidence, and operational constraints for the CodexBar test-economy workstream.

Governing artifact: `spec.codexbar-test-economy-20261212`

Continuity owner: CodexBar repository coordinator (`ba1ea6e4-6bcf-406d-91cf-9d8b8a376079:ws-bar`)

Consumers: CodexBar maintainers and workstream dispatcher

Authority effect: none
<!-- codex-section:end id="worknote.codexbar-test-economy-20261212#ctx.artifact-header.001" -->

## Environment and operational guardrails

- Host: `MJoness-Mac-mini-4.local` (ARM64 Apple Silicon Mac Mini, 12 cores, 32 GiB RAM, Xcode 27.2 / Swift 6.4.2, Python 3.14.9).
- Storage admission: `/System/Volumes/Data` began at 78 GiB free and dropped to 33–37 GiB free (34 GiB at completion) due to concurrent sibling repositories, below `Scripts/build_jobs.py`'s 40 GiB floor. All CodexBar worktrees kept zero `.build` directories; local `make test` was therefore unavailable and is reported truthfully as unexecuted locally.
- Local verification executed: pinned `swiftformat 0.61.1 --lint`, pinned `swiftlint 0.65.0 --strict --no-cache`, `swiftc -parse` (Debug and Release), `./Scripts/regenerate-codex-parser-hash.sh --check`, Python/shell CI test suites (`test_swift_test_artifact.py`, `test_swift_test_native.py`, `test_swift_test_evidence.py`, `test_ci_shard_weights.py`, `test_ci_macos_input_mtimes.py`, `test_build_jobs.py`, `test_ci_isolated_commands.py`, `test_swift_test_sharding.sh`, `test_ci_path_gate.sh`, `test_swift_test_process_cleanup.py`, `test_verify_packaged_app_launch.py`, `test_jones_update_harness.py`, `test_codexbar.py`, `Scripts/lint.sh`), and documentation checks (`check-documentation-links.mjs`, `generate-llms.mjs --check`).
- Full compile, lint, and test qualification ran on hosted GitHub Actions (`Jones-Systems/CodexBar`, repo ID `1425008735`, node `R_kgDOVO_oXw`, app ID `15368`, workflow ID `388934113`) across `macos-26` arm64, `ubuntu-24.04` x64, `ubuntu-24.04-arm`, and `x86_64-swift-linux-musl`.
- Per workstream boundaries, no local Jones app build/replacement, sudo, credential access, live provider probe, history rewrite, or branch/worktree deletion was performed.

## Verified before / after CI measurements

Baseline references:
- `main` push [48935112608](https://github.com/Jones-Systems/CodexBar/actions/runs/48935112608) (`8056e29c6`, macOS-only path gate).
- Full-platform PR #77 [48926576859](https://github.com/Jones-Systems/CodexBar/actions/runs/48926576859) (`30607be1a`, all required jobs).

Post-merge references:
- Combined `main` push [49219080797](https://github.com/Jones-Systems/CodexBar/actions/runs/49219080797) (`c30b067c2`, combining all 10 speedup/removal PRs `#80`–`#89`; one-time cold `--disable-index-store` macOS build seeded the new `main` SwiftPM cache; Linux jobs ran `main` release builds).
- Warm-cache full-platform PR #90 [49221842854](https://github.com/Jones-Systems/CodexBar/actions/runs/49221842854) (`5111f8e59`, post-speedup tree + rebalanced shard weights + seeded `--disable-index-store` cache).

| Metric | Baseline `main` (`48935112608`) | Baseline PR #77 (`48926576859`) | Post-merge `main` (`49219080797`) | Warm Post-Speedup PR #90 (`49221842854`) | Delta vs Baseline |
| --- | ---: | ---: | ---: | ---: | ---: |
| Discovered identities / selections (`normal`) | 6,685 / 677 | 6,685 / 677 | 6,641 / 676 (675 hosted) | 6,641 / 676 (675 hosted) | -44 exact dup/redundant (`#81`), 0 skips |
| Sum of observed Swift suite durations | 517.0s | — | **275.15s** | — | **-241.9s (-46.8% / 1.88x)** |
| `swift-build-macos` job | 228s | 230s | 819s\* (cold cache seed) | **145s** | **-83s to -85s (-37.0%)** |
| `Build and export macOS tests once` step | 160.0s | 155.0s | 750s\* (680.7s cold build) | **57s** (9.30s warm build) | **-98s to -103s (-63.2% / 2.75x)** |
| `native-tool-preflight` (`ci_swift_test_native.py`) | 15.4s | — | **3.92s** | **3.38s** | **-11.5s to -12.0s (4.5x)** |
| Handoff archive (`.tar.gz` / payload / entries) | 889 MiB / 2.98 GiB / 18,421 | 889 MiB / 2.98 GiB / 18,410 | **346.9 MiB / 1.39 GiB / 3,383** | **346.9 MiB / 1.39 GiB / 3,383** | **-61.0% archive / -53.4% payload / 5.45x fewer entries** |
| `export_build` / artifact upload / download | 33.9s / 17s / 40s+ | 82.8s / 22s / 71s | **22.8s / 7s / 6–7s** | **~23s / 17s / 13–15s** | **2–10x faster transfer** |
| `restore_build` (handoff shards) | 40.8s | 37.0s / 34.6s | **20.36s** | **16.62s / 10.05s** | **-20.4s to -24.6s (2.2x–3.4x)** |
| `swift-test-macos (0, 2)` job / step / exec | 348s / 312.4s / 253.9s | 343s / 311.1s / 258.0s | **239s / 203s / 158.7s** | **227s / 195s / 150.9s** | **-116s to -121s job (-34.8%)** |
| `swift-test-macos (1, 2)` job / step / exec | 388s† / 337.2s† / 313.4s | 355s / 319.8s / 268.5s | **222s / 196s / 165.1s** | **223s / 186s / 154.2s** | **-132s to -165s job (-37.2% to -42.5%)** |
| Shard job / execution skew (`0, 2` vs `1, 2`) | 40s / 59.5s | 12s / 10.5s | 17s / 6.4s (stale weights) | **4s / 3.25s** (rebalanced) | **Dead-even shards** |
| `lint` job (`ubuntu-24.04`) | 117s | 123s | **32s** | **35s** (29s on PR #86) | **-82s to -94s (-71.5% / 3.5x–4.2x)** |
| `build-linux-musl-cli` (PR debug / `main` release) | skipped | 235s (PR debug) | 314s (`main` release) | **161s** (136s on PR #88) | **-74s to -99s PR debug (cached SDK 1s, SQLite 0s)** |
| `build-linux-cli` (x64 / arm64) | skipped | 105s / 114s | 323s / 292s (`main` release) | 226s / 211s (cold app cache on `Scripts/`) | Toolchain restore cached (`swiftly` fast-path) |
| Full-platform push-to-required-green wall | — | 651s (10.85m) | — | **399s (6.65m)** | **-252s (-38.7% / 1.63x); well under 10m target** |
| macOS + lint aggregate runner-seconds | 1,112s (18.53m) | 1,069s (17.82m) | 1,331s\* (cold build) | **648s (10.80m)** | **-464s vs `main` (-41.7% / 1.72x)** |
| Full-platform aggregate runner-seconds | — | 1,529s (25.48m) | 2,013s\* (cold + release) | **1,246s (20.77m)** | **-283s (-18.5%; all jobs <= 227s vs 390s target)** |

\* One-time cold macOS rebuild in `49219080797` occurred because PR #89 switched `BUILD_COMMAND` to `--disable-index-store`; `49219080797` seeded the new cache so PR #90 achieved a 9.30s warm build (57s total build+export, 145s job).
† Baseline shard 1 of `48935112608` took the macOS OS-build skew rebuild path (`fallback: rebuilt`).

### Selected suite-level speedups (`48935112608` -> `49219080797`)

| Suite | Baseline | Post-merge | Speedup |
| --- | ---: | ---: | ---: |
| `TTYIntegrationTests` | 43.0s | **4.16s** | **10.3x** |
| `ClaudeDirectUsageFallbackTests` | 17.0s | **< 1.8s** | **> 9.4x** |
| `ClaudeCLISessionTests` | 15.1s | **1.92s** | **7.9x** |
| `ClaudeOAuthDelegatedRefreshCoordinatorTests` | 9.8s | **< 1.8s** | **> 5.4x** |
| `RepositorySyncJournalTests` | 8.1s | **< 1.8s** | **> 4.5x** |
| `CLIServeRawHTTPTests` | 5.6s | **< 1.8s** | **> 3.1x** |
| `AdaptiveRefreshTimerTests` | 5.6s | **< 1.8s** | **> 3.1x** |
| `KiroStatusProbeTests` | 34.1s | **11.23s** | **3.0x** |
| `TTYCommandRunnerEnvTests` | 16.1s | **6.21s** | **2.6x** |
| `SubprocessRunnerTests` | 9.9s | **4.15s** | **2.4x** |
| `CostUsageJsonlDifferentialTests` | 13.4s | **6.60s** | **2.0x** |
| `CostUsageFairSchedulingTests` | 34.3s | **20.79s** | **1.65x** (-13.5s) |
| `CostUsageCacheWideMigrationTests` | 23.7s | **15.49s** | **1.53x** (-8.2s) |
| `CostUsagePerformanceGateTests` | 12.9s | **9.98s** | **1.29x** (-2.9s) |
| `CostUsageBoundedProgressTests` | 19.3s | **16.35s** | **1.18x** (-3.0s) |

## Delivery and merge ledger (all 11 merged code/script/test PRs)

Every PR was merged into `Jones-Systems/CodexBar` `main` using a merge commit with GitHub's expected-head SHA guard after verifying open non-draft state, `MERGEABLE`, zero unresolved review threads, exact changed-path scope, and all applicable required checks from GitHub Actions (`app_id=15368`, `workflow_id=388934113`):

| Order | PR | Branch | Head SHA | Merge Commit (`main`) | Scope |
| --- | --- | --- | --- | --- | --- |
| 1 | [#82](https://github.com/Jones-Systems/CodexBar/pull/82) | `work/test-economy-ba1ea6e4-handoff` | `4d62568c6` | `9bdf7f09b` | Parallel gzip + inline SHA-256 export, streaming restore, `ci_swift_test_native.py` closure speedup |
| 2 | [#87](https://github.com/Jones-Systems/CodexBar/pull/87) | `work/test-economy-ba1ea6e4-sync-http-audit` | `4eccc4bfc` | `c88f99582` | Sync journal, `CLILocalHTTPServer` self-pipe, watchdog clock, `CookieHeaderCache`, audits, token refresh |
| 3 | [#89](https://github.com/Jones-Systems/CodexBar/pull/89) | `work/test-economy-ba1ea6e4-handoff-prune` | `cc62dccf8` | `4ba7ab05b` | `--disable-index-store` for test builds + export-time `.build` archive pruning |
| 4 | [#80](https://github.com/Jones-Systems/CodexBar/pull/80) | `work/test-economy-ba1ea6e4-pty-process` | `9a3e67412` | `12adc135e` | Deterministic PTY/process/subprocess/login test synchronization |
| 5 | [#81](https://github.com/Jones-Systems/CodexBar/pull/81) | `work/test-economy-ba1ea6e4-removals` | `dca222e8b` | `18d9d851e` | Separate removal-only PR: -1,492 net LOC, 44 net duplicate/redundant `@Test`s + 6 dead helpers/fixtures |
| 6 | [#84](https://github.com/Jones-Systems/CodexBar/pull/84) | `work/test-economy-ba1ea6e4-costusage-store` | `b0e0f7d7e` | `840b37c8e` | `CostUsageStore*.swift` encoder hoisting, `file_id` resolution, unchanged-file skip, zero-page `VACUUM` skip |
| 7 | [#83](https://github.com/Jones-Systems/CodexBar/pull/83) | `work/test-economy-ba1ea6e4-lint-ci` | `a6d3ddfe4` | `bb287c869` | Parallel `lint.sh`, fast Python test suites, `.build/lint-tools` & Linux/musl CI toolchain/SDK/SQLite caching |
| 8 | [#85](https://github.com/Jones-Systems/CodexBar/pull/85) | `work/test-economy-ba1ea6e4-costusage-tests` | `22d46866e` | `a296b79d8` | Shared CostUsage test corpora, builders, and differential matrix speedups (15 test files, 0 `Sources/`) |
| 9 | [#88](https://github.com/Jones-Systems/CodexBar/pull/88) | `work/test-economy-ba1ea6e4-harness-ui-codex` | `22bf25b93` | `438eee002` | Shared test harness isolation (`TestStores`/`SettingsStore`/`UsageStore`/`DisplayLink`) + StatusMenu/timer/Codex refresh |
| 10 | [#86](https://github.com/Jones-Systems/CodexBar/pull/86) | `work/test-economy-ba1ea6e4-claude-parser` | `9941b5d3b` | `c30b067c2` | Claude PTY/OAuth/Login `#if DEBUG` timing overrides + hot CLI/date parser optimizations |
| 11 | [#90](https://github.com/Jones-Systems/CodexBar/pull/90) | `work/test-economy-ba1ea6e4-shard-weights` | `5111f8e59` | `800186f24` | Rebalanced `Scripts/test_shard_weights.json` (675 selections, 0.52s predicted / 4s observed shard skew) |

## Separate removal-only PR (#81) survivor-coverage summary

- **Dead / obsolete test artifacts removed (6 + 1 fixture, 0 remaining references)**: `GeminiAPITestHelpers.swift`, `MenuCardTestDateFormatting.swift`, `ResetCountdownDayRolloverTests.swift`, `TestsLinux/ResetCountdownDayRolloverLinuxTests.swift`, `Fixtures/codex-config-amazon-bedrock.toml`, and unused `KiroTestCompletionMarker` in `KiroStatusProbeTestSupport.swift` (retired-provider leftovers from `39ebae79e`).
- **Exact duplicate / redundant / trivial `@Test` removals (44 net removed; all behavior covered by unguarded cross-platform or sibling suites)**:
  - `Tests/CodexBarTests/CLICardsRendererTests.swift` (21 `@Test`s) -> byte-for-byte identical survivor `TestsLinux/CLICardsRendererTests.swift`.
  - `Tests/CodexBarTests/CLICardsClaudeSwapTests.swift` (15 `@Test`s; 1 unique test + `.reloginRequired` assertion ported to `TestsLinux/CLICardsClaudeSwapTests.swift`) -> all 15 tests now run on both macOS and Linux via `TestsLinux/CLICardsClaudeSwapTests.swift`.
  - `Tests/CodexBarTests/CLIArgumentParsingTests.swift` (1 `@Test`) -> duplicate of `TestsLinux/PlatformGatingTests.swift:175-186`.
  - `Tests/CodexBarTests/ClaudeConfigPathsTests.swift` (4 `@Test`s; unique tilde test retained) -> duplicate of `TestsLinux/ClaudeNativeProfileServiceLinuxTests.swift:6-41`.
  - `Tests/CodexBarTests/UsageFormatterTests.swift` (2 `@Test`s) -> duplicate of `TestsLinux/UsageFormatterLinuxTests.swift:6-14`.
  - `Tests/CodexBarTests/MenuCardOptionalUsageModelTests.swift` (1 `@Test`) -> intra-target duplicate of `MenuCardModelCodexProjectionTests.hides codex credits when disabled`.
  - `Tests/CodexBarTests/ClaudeKeychainLiveProofTests.swift` (1 trivial helper-only `@Test`) -> production policy covered by `KeychainNoUIQueryTests.swift` and both retained live proof tests.

## Notes on CI repairs during delivery

- **PR #80**: Fixed SwiftFormat decimal grouping (`10_000 -> 10000`) on `usleep` calls.
- **PR #83**: Switched `swiftly` toolchain discovery in `.github/workflows/ci.yml` to `swiftly use --print-location` + symlink-aware `find` (`-type f -o -type l`) because Linux Swift toolchains symlink `usr/bin/swift`.
- **PR #84**: Dropped redundant 6th `encoder:` parameter on `CostUsageStore.persistFile` (used `self.jsonEncoder` directly) to satisfy SwiftLint `function_parameter_count`.
- **PR #85**: Restored 3-argument `seedCodexSessionFile(day:filename:contents:)` signature required by `CostUsageFixtureSeedTests.swift:74` function-value array and fixed formatting/lint violations.
- **PR #86**: Bound immutable `let` environment copies before `Task` capture in `ClaudeCLISessionTests.swift`, and replaced `hasColon` with `hasMinuteSeparator` (`:` or digit-`.`-digit) in `ClaudeStatusProbe.swift` so dot-separated times (`5.27am`) continue parsing via ICU `h:mma` while keeping the file under SwiftLint's 1,500-line limit.
- **PR #88**: Updated 8 shifted `Sources/CodexBar/UsageStore.swift` line anchors in `ProviderArchitectureGatekeeperTests.swift` and replaced `String(decoding:as:)` with `String(bytes:encoding:)` in `CodexUsageFetcherFallbackTests.swift`.
