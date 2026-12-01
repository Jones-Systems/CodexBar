# Cold-build and app-size observation — run 40199152659

Verified terminal success at 2026-10-25 10:23:55 AM EDT; observed at 2026-10-25 10:27:24 AM EDT.
Baseline `91bd5fb4af704da9181212bea636d527a058e615` then candidate `ba523f60b7161e70a3afd201f87d49dd2b0e37fe`; harness `16ae87423ca9017ef9f42d8a46a18ae6fff2f86a`.

This is one source-bound observation on one hosted Mac, not a general causal speedup claim.

## Compile and assembly timings

| Phase | Baseline outer seconds | Candidate outer seconds | Delta seconds |
| --- | ---: | ---: | ---: |
| debug | 620.659 | 498.384 | -122.275 |
| prepare | 12.638 | 13.590 | +0.952 |
| release | 376.355 | 262.954 | -113.401 |
| widget | 258.738 | 140.462 | -118.275 |
| assembly | 4.073 | 1.331 | -2.741 |

Swift internal debug build seconds: [614.98] → [494.27].
Swift internal release build seconds: [374.53] → [260.76].
Outer timers include wrapper, fresh dependency resolution/download/planning and process drain; internal Swift timers are separate.

## Product bytes

| Metric | Baseline | Candidate | Delta | Percent |
| --- | ---: | ---: | ---: | ---: |
| raw_release_products.app | 62.259 MiB | 37.992 MiB | -24.267 MiB | -38.98% |
| raw_release_products.cli | 40.160 MiB | 19.973 MiB | -20.187 MiB | -50.27% |
| raw_release_products.watchdog | 0.056 MiB | 0.056 MiB | 0.000 MiB | +0.00% |
| stripped_staged_products.app | 32.986 MiB | 20.048 MiB | -12.938 MiB | -39.22% |
| stripped_staged_products.cli | 21.951 MiB | 11.160 MiB | -10.791 MiB | -49.16% |
| stripped_staged_products.watchdog | 0.052 MiB | 0.052 MiB | 0.000 MiB | +0.00% |
| stripped_staged_products.widget | 19.419 MiB | 9.784 MiB | -9.635 MiB | -49.62% |
| components.frameworks | 2.798 MiB | 2.798 MiB | 0.000 MiB | +0.00% |
| components.helpers | 22.415 MiB | 11.212 MiB | -11.203 MiB | -49.98% |
| components.main | 32.986 MiB | 20.048 MiB | -12.938 MiB | -39.22% |
| components.resources | 9.720 MiB | 9.144 MiB | -0.576 MiB | -5.93% |
| components.widget | 19.849 MiB | 9.800 MiB | -10.050 MiB | -50.63% |
| expanded_bundle | 87.771 MiB | 53.004 MiB | -34.767 MiB | -39.61% |
| standalone_cli_adjacent_core_payload | 0.412 MiB | 0.000 MiB | -0.412 MiB | -100.00% |
| standalone_cli_raw_combined_payload | 40.572 MiB | 19.973 MiB | -20.599 MiB | -50.77% |
| standalone_cli_stripped_combined_payload | 22.363 MiB | 11.160 MiB | -11.203 MiB | -50.10% |

Watchdog sizes match while SHA256s differ. Exact integer byte values, binary SHA256 values and file manifests are preserved in measurement-summary.json and payload/*-inventory.json. Component rows partition the relevant app subtrees; raw/staged/standalone payload rows overlap and must not be added together.
Expanded bundle files: 419 → 227. Both have 9 links / 213 link-payload bytes, excluded from regular-file bytes. The old adjacent CLI Core-resource payload is separate; it falls from 432,040 bytes to zero. .build, dSYMs and transfer ZIP bytes are excluded.

## Work, elapsed time and environment

Ten timed commands: baseline 1272.462s + candidate 916.722s = 2189.184s. Driver wall 2220.684s; one active Mac job 2243s; workflow creation-to-terminal 2247s. Ordinary candidate job was skipped and consumed no measured Mac slot. API step/job timestamps have second precision.
Driver work outside timed commands: 31.500s (clone, identity/native checks, inventory and cleanup). Job time outside timed commands: 53.816s including checkout/fixtures/upload/cleanup. These are elapsed observations, not billed minutes or CPU utilization.
Same actual native observation in all four phases: Xcode 26.3 build 17C529, Swift/SwiftPM 6.2.4, toolchain ba0d494e3bd99ca718c3b866478aecef3929bd982e54bdcc30bc90259845ac4f; image macos26 / 20261013.0424.1; macOS 26.6.2 build 25G83; SDK 26.2 build 25C58; arm64 Apple M1 (Virtual). Tool byte hashes and exact paths are retained in the summary.

## Qualification and integrity

Verified 28 historical input hashes, 5 harness hashes, four identical native observations, four cold-absence assertions, ten command success/drain records, four phase cleanup absences and the final measurement-root absence. All 12 retained logs are complete and match their producer full-log hashes. Sample JSON receipts match the result manifest; both app inventories and component totals recalculate exactly.
Both sources retained locked KeyboardShortcuts revision 1aef85578fdd4f9eaeeb8d53b7b4fc31bf08fe27, unchanged Package.resolved, identical preparation/patch hashes and patched Utilities.swift SHA256 ae563cfdf39ec7c851c7c0df1804ec88224c69a6903b78e36b538d7e6e5cce5d.
GitHub artifact 12602076848: 217.396 KiB ZIP; 2.959 MiB expanded JSON/text in 17 entries; SHA256 sha256:cc6e4ff72e419acc96e4b6fe183f32288f723e0f04cb7660cb00ca4e324c62db. ZIP digest, CRCs, UTF-8/text/entry containment and byte caps passed. No native binary/build payload was fetched. Download/extraction scratch removal and absence were verified.
The result is a complete non-distributable unsigned assembly with no new package signature. Existing linker/vendor signature metadata is present (nine Mach-O components per bundle); signature validity was not verified. No app/provider launch, signing/release/install effect is proved or implied. Native successful phase cleanup was observed; this successful experiment did not exercise cancellation/failure of the full material build.

## Limits and next actor

- One baseline-first pair; no statistical/general causal speedup inference.
- Outer timers include fresh dependency resolution/download/planning and drain; internal Swift timers have different scope.
- Project/dependency state was cold; OS/SDK page caches, network/load, order and shipped system modules were uncontrolled.
- No new package codesign or app/provider launch in the reviewed measurement route; linker/vendor signature metadata exists and validity was not verified.
- Native binary bytes/hashes are source-bound harness observations; binaries were deliberately not downloaded or independently rehashed.
- Only normal-profile test products were compiled; the measured historical test suites were not executed.
- No rerun, new campaign, source/Git/PR change, merge/install/host effect by this observer.

All five observation cycles were consumed without resetting the budget. No further observation is armed. Root owns interpretation/source integration and any subsequent authorization; the accepted project finish line remains PR-only.
