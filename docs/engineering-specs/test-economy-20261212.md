# Engineering Spec — Test Economy & Execution Speedup (2026-12-12)

<!-- codex-section:begin id="spec.codexbar-test-economy-20261212#ctx.artifact-header.001" -->
Artifact Type: `engineering-spec`

Artifact ID: `spec.codexbar-test-economy-20261212`

Purpose: Achieve durable reductions in wall time and aggregate runner-seconds across CodexBar Swift tests, macOS build handoff, lint, and Linux CI without weakening behavioral, identity, auth, scale, or platform coverage.

Governing artifact: `none`

Decision owner: CodexBar maintainers

Consumers: CodexBar test-economy coordinator (`workstream ba1ea6e4-6bcf-406d-91cf-9d8b8a376079:ws-bar`), implementation leaves, and CI maintainers

Authority effect: none
<!-- codex-section:end id="spec.codexbar-test-economy-20261212#ctx.artifact-header.001" -->

## Scope and baseline

Base revision: `8056e29c6217aeaf95ebcbbfc44a8b5e1c15d9ec` on canonical `Jones-Systems/CodexBar` (`origin/main`), verified clean with 0 open PRs.

Representative CI baselines:
- Main push [48935112608](https://github.com/Jones-Systems/CodexBar/actions/runs/48935112608) (`8056e29c6`, macOS-only path gate): 1,112 runner-seconds (18.53 min), 6,685 discovered identities across 677 selections (`normal` profile).
  - `swift-build-macos`: 228s job (`Build and export`: 160.0s = 102.5s build + 5.4s discovery + 33.9s export + 15.4s preflight).
  - `swift-test-macos (0, 2)` (handoff): 348s job (`Swift Test`: 312.4s = 40.8s restore + 16.1s discovery + 253.9s serial execution).
  - `swift-test-macos (1, 2)` (skew rebuild): 388s job (`Swift Test`: 337.2s = 17.4s warm build + 6.3s discovery + 313.4s serial execution).
  - `lint`: 117s job (`test_swift_test_process_cleanup.py`: 35.6s, `swiftlint`: 21.9s, `test_verify_packaged_app_launch.py`: 11.0s, all portable checks run serially).
  - Sum of 645 observed Swift suite wall durations: **517.0s**. Top 45 suites account for **419s (81.1%)**; top 20 account for **311s (60.1%)**; 62 individual tests >= 1.5s account for **245.3s (47.5%)**.
- Full-platform PR [48926576859](https://github.com/Jones-Systems/CodexBar/actions/runs/48926576859) (`30607be1a`, all required jobs): 1,529 runner-seconds (25.48 min), wall 651s.
  - `swift-build-macos`: 230s (`export_build`: 82.8s on 2.98 GiB `.build`, 889 MiB `build.tar.gz`, 18,410 entries).
  - `swift-test-macos (0, 2)` / `(1, 2)`: 343s / 355s (`restore_build`: 37.0s / 34.6s; execution: 258.0s / 268.5s).
  - `build-linux-musl-cli`: 235s (Swift 6.2.1 install 33s + Static SDK 15s + SQLite 22s + debug build 150s, uncached).
  - `build-linux-cli` (x64 / arm64): 105s / 114s (toolchain cache hit still runs 11–14s `swiftly` reinstall + 31–40s build + 25–28s tests).

## Implemented architecture (PRs #80–#90)

Every optimization preserves behavioral, identity, OAuth/auth, credential-siloing, scale-proof, negative-case, and cross-platform contracts without trading higher aggregate runner compute for apparent wall speedup:

1. **Swift test execution hotspots (`517.0s -> 275.15s` serial suite sum, `-46.8%` / `1.88x`)**:
   - **PTY / TTY / Subprocess / Login (PR #80)**: Replaced blind discovery/settle delays with `#if DEBUG` `@TaskLocal` synchronization hooks (`SpawnedProcessGroup.withOutputHolderBeforeDiscoveryHookForTesting`) and `beforeTimeoutDeadline` readiness hooks (`ShellCommandLocator`), switched subprocess fixtures to `os.fork()` + `os.setsid()`, tightened `SubprocessRunner` exit poll granularity (`50ms -> 10ms`) within unchanged deadlines, and synchronized `CodexLoginRunnerTests` trap arming via atomic PID files.
   - **CostUsage store & test fixtures (PR #84 & PR #85)**: Hoisted `JSONEncoder`/`JSONDecoder` per load/save, resolved `file_id` once per path, skipped unchanged-file rewrites and duplicate `fileAggregates` passes, avoided redundant `VACUUM` on brand-new 0-page DBs (`auto_vacuum=INCREMENTAL` before WAL) and `incremental_vacuum` when 0 rows were deleted (`CostUsageStore*.swift`, `CodexParserHash` unchanged); shared immutable corpora and optimized test builders across 15 CostUsage test files while keeping high-limit scale proofs and differential parity intact.
   - **Claude & Codex provider / OAuth / CLI parser (PR #86)**: Added `#if DEBUG` `@TaskLocal` startup/settle/timeout/poll overrides in `ClaudeCLISession`, `ClaudeStatusProbe`, `ClaudeUsageFetcher`, and `ClaudeOAuthDelegatedRefreshCoordinator` (production Release defaults unchanged), hoisted static regexes and thread-local `DateFormatter`s in `TextParsing`, `ClaudeStatusProbe` (including dot-separated time support), `CodexStatusProbe`, and `CostUsageModels`.
   - **Sync / HTTP / Watchdog / Cache / Audits (PR #87)**: Replaced 256-fsync journal seeding with schema-validated seed + 4 real `fsync` transactions, added portable POSIX self-pipe wakeup (`Darwin`/`Glibc`/`Musl`) to `CLILocalHTTPServer.stop()`, injected synthetic clock/poll intervals in `MainThreadHangWatchdog`, added `#if DEBUG` display-refresh inspection in `CookieHeaderCache`, cached repo Swift files with UTF-8 byte prefilters in security/architecture audits, and replaced sleeps with `CheckedContinuation` wakeups.
   - **Shared test harness & UI / Codex refresh (PR #88)**: Disabled `ConfigFileWatcher` and live 30 FPS `DisplayLinkDriver` WindowServer ticks by default under tests (preserving production behavior and `isRunning` state), gated ambient `FileCodexAccountUsageSnapshotStore` hydration and synchronous `PathBuilder.effectivePATH` under `.testing`, switched `testSettingsStore` to `InMemoryUserDefaults()`, added `defer { controller.releaseStatusItemsForTesting() }` across 67 `StatusMenu*` controllers, converted `CodexUsageFetcherFallbackTests` stubs to POSIX `/bin/sh`, prevented unintended live `status.openai.com` checks in tests, and replaced 15 polling loops with `TestConditionSignal`.
   - **Shard-weight rebalancing (PR #90)**: Rebuilt `Scripts/test_shard_weights.json` (675 normal-profile selections, 100% matched from post-speedup `main` run `49219080797`), cutting shard skew from 40.69s (round-robin) / 15.26s (stale weights) down to 0.52s predicted (`4s` observed: `227s` vs `223s`).
2. **macOS build handoff & native compatibility (PR #82 & PR #89)**:
   - Streamed RFC 1952 multi-member parallel gzip compression with inline SHA-256 hashing during `export_build`, eliminated rewind pass with bounded multi-worker extraction in `restore_build`, parallelized `Host` probes, and eliminated `Path.is_relative_to()` and repeated `prove_missing()` hotspots in `ci_swift_test_native.py` (preserving byte-identical `codexbar.swift-test-native/v1` fingerprints and fail-closed verification).
   - Passed `--disable-index-store` to `swift build --build-tests` (updating `BUILD_COMMAND` in `ci_macos_input_mtimes.py`) and pruned compiler/VCS intermediates (`*.build/`, `ModuleCache/`, `index/`, `repositories/`, `checkouts/*/.git/`) at export time while leaving producer `.build` intact on disk for `actions/cache/save`.
   - Verified results: archive shrank **889 MiB -> 346.9 MiB (-61.0%)**, uncompressed handoff payload **2.98 GiB -> 1.39 GiB (-53.4%)**, archived entries **18,421 -> 3,383 (5.45x fewer)**, `native-tool-preflight` **15.4s -> 3.4–3.9s**, `Build and export` **155–160s -> 57s** (warm build **9.30s**), `swift-build-macos` **228–230s -> 145s**, `restore_build` **34.6–40.8s -> 10.1–16.6s**.
3. **Portable `lint` job & Linux CI setup (PR #83)**:
   - Parallelized independent checks in `Scripts/lint.sh` with buffered output and process-group teardown, sped up `test_swift_test_process_cleanup.py`, `test_verify_packaged_app_launch.py`, `test_jones_update_harness.py`, and `test_codexbar.py`, cached `.build/lint-tools`, cached pinned Swift/Static-SDK/SQLite artifacts in `build-linux-musl-cli`, and added cache-hit fast-path for `swiftly` in `build-linux-cli` while preserving GPG/SHA verification on cache misses and `readelf` static-linkage checks.
   - Verified results: `lint` **117–123s -> 29–35s (3.5x–4.2x faster)**; `build-linux-musl-cli` PR debug **235s -> 136–161s** (cached SDK restore 1–2s, cached SQLite 0s).
4. **Separate removal-only right-sizing (PR #81)**:
   - Removed 6 dead/obsolete test files/symbols/fixtures left from retired providers and 44 net exact duplicate/redundant `@Test` declarations (porting 1 unique macOS test to unguarded `TestsLinux/CLICardsClaudeSwapTests.swift`), reducing test code by **-1,492 net LOC** (`6,685 -> 6,641` exact discovered identities, 0 coverage loss).

## Verified outcomes and follow-up headroom

- Full-platform PR wall time (`49221842854`, PR #90): **399s (6.65 min)** vs **651s (10.85 min)** baseline (**-38.7%**, well within the 10-minute `AGENTS.md` median target; slowest required job **227s <= 390s**).
- macOS + lint aggregate compute: **648s (10.80 min)** vs **1,112s (18.53 min)** baseline (**-41.7% / -464s**).
- Full-platform aggregate compute: **1,246s (20.77 min)** vs **1,529s (25.48 min)** baseline (**-18.5% / -283s**, with Linux x64/arm64 taking cold app-cache rebuilds on `Scripts/` changes).
- **Deferred follow-up candidate**: Within-shard 2-way process concurrency (serial UI/timing lane + one headless core/CLI worker in `ci_swift_test_by_suite.py`) was evaluated as research-only and intentionally deferred to avoid WindowServer/WebKit/watchdog contention without multi-run flake qualification.

## Ownership and delivery contracts

- Coordinator owned Git publication, PR creation, CI monitoring/repair, qualifying merge verification (`Jones-Systems/CodexBar`, repo ID `1425008735`, node `R_kgDOVO_oXw`, workflow ID `388934113`, app ID `15368`), spec/work note, and dispatcher milestones.
- All 11 code/script/test PRs (`#80`–`#90`) were merged via GitHub's expected-head merge guard without bypass, branch deletion, history rewrite, local app replacement, or live credential/provider access.
- See [test-economy-20261212 work note](../work-notes/test-economy-20261212.md) for the complete PR ledger, survivor-coverage evidence, and measured CI tables.
