# Qualified compile-once run 40148474449

[PR40](https://github.com/Jones-Systems/CodexBar/pull/40) head `951c99a96b052e1a70898e75330554403bb643b3` has all nine exact-head jobs successful in [this completed run](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449). This report uses three root-owned complete job logs plus one bounded completed-run jobs/steps read. No new workflow, benchmark, artifact download or native execution was started. PR40 source and remote remain held at the qualified head; PR41 integration belongs to the coordinator/product owner.

The three macOS active-job intervals total **2,476 seconds / 41.266667 runner-minutes**. The queue-excluded macOS dependency path is **1,706 seconds / 28m26s**: producer 890s plus the longer worker 816s. Including `changes` (12s) and aggregate (6s), the required-workflow dependency path is **1,724 seconds / 28m44s**; independent lint/Linux branches are shorter. The macOS wall span is 28m29s and the full workflow span is 28m51s, which include interjob gaps. These are active durations, not billing-rounded or macOS-multiplied credits. Jobs ran from 2026-10-24 20:54:05 EDT through 2026-10-24 21:22:34 EDT.

## Three-job phases

| Phase, seconds | Producer | Shard 0 | Shard 1 |
| --- | ---: | ---: | ---: |
| Active job duration (API, 1s resolution) | 890.000 | 770.000 | 816.000 |
| Swift Build complete internal timer | 617.020 | 0.000 | 0.000 |
| Harness test-product build (reported to 0.1s) | 622.500 | 0.000 | 0.000 |
| Native host precheck | 8.389 | 12.912 | 13.346 |
| Native selected-tool preflight closure | 15.004 | — | — |
| Native postbuild host recollection | 8.135 | — | — |
| Native postbuild/staged closure | 26.917 | 25.647 | 39.257 |
| Export complete .build archive | 44.527 | — | — |
| Upload build artifact action step (API) | 13.000 | — | — |
| Download build artifact action step (API) | — | 37.000 | 72.000 |
| Inclusive worker restore (contains native host + closure) | — | 57.892 | 76.176 |
| Restore/integrity/extraction/install residual after subtracting native | — | 19.334 | 23.573 |
| Discovery (reported to 0.1s) | 6.300 | 15.900 | 23.100 |
| Execution incl. restored-build cleanup (reported to 0.1s) | 0.000 | 636.000 | 614.800 |
| Successful group attempt timer sum | 0.000 | 634.476 | 612.415 |
| Harness total (reported to 0.1s) | 734.600 | 713.000 | 718.100 |
| Transfer-directory cleanup step (API, coarse) | 1.000 | 0.000 | 0.000 |

These rows overlap and must not be summed. Worker restore includes native host precheck and staged closure; its 19.334s/23.573s residual includes integrity, extraction, atomic installation and bookkeeping, which were not separately instrumented. The Swift internal 617.02s build timer and harness 622.5s build timer have different boundaries. Summary timers are reported to 0.1s; extra displayed zeros do not add precision. Total native collection across all three jobs is **149.605803s / 2.493430 runner-minutes**, including both producer passes.

The upload blob log interval is 11.044099s inside its 13s action step. Download log intervals are 36.059462s and 71.335259s inside the 37s/72s action steps; these cover the action's transfer/processing interval, not an isolated network benchmark. Producer cache restore took 22s, locale/Swift-format checks 63s and post-cache work 32s (API step resolution 1s); these remain inside its 890s job interval.

## Actual handoff and selected test results

The producer ran exactly one `swift build --build-tests`. Both workers report **0.0s test build time**, emit no `Build complete!` marker or build command, and use `--skip-build` for discovery and every group. Every group command preserves `--no-parallel`. This is test-product compile-once proof; skip-build SwiftPM can still parse package metadata.

Producer selected-tool preflight completes with 61 images / 6,238 edges. Postbuild and both independently recomputed staged closures match at **85 images / 9,597 edges**, with 645 memo misses, 844 memo hits and 51 process contexts. Both workers emit `status=verified`, `mode=complete-fingerprint` across producer image `20261013.0424.1` and worker image `20261021.0445.8`. This run uses complete native compatibility, with no exact-image fallback. Producer/worker artifact identity dictionaries differ only in image revision; source/run/attempt/profile/package/lock/workflow/workspace/toolchain/arch match. The actual checkout is GitHub's PR merge revision `c0b54c684f21e12c3e86c7ae70888f3bec07fa4b`, while the jobs API binds PR head `951c99a96b052e1a70898e75330554403bb643b3`.

All three discovery arrays are exactly equal: **7,358 unique identities**, SHA256 `67d0307bbff37082f0df4ff1e1a95181e8bacf43d886e13801fd28f72216a49b` (independently recomputed). Normal-profile execution partitions 697 selections disjointly: 349 in shard 0 and 348 in shard 1. The groups in selection events exactly match attempted selections. All **88 + 87 = 175 groups** pass on first attempts with exit code 0, **zero retries, recovered groups or timeouts**. All 175 Swift Testing run summaries report success; no group reports a zero-test Swift Testing run.

Swift Testing success summaries report 3,773/3,451 tests; these counts retain that framework's parameter/skip semantics and are not asserted to equal discovered identities or actual executed counts. There are **five explicit Swift Testing skip records** (four/one), including opt-in proof/live and race cases. XCTest summaries report **51/41 selected cases**, **16/10 skipped cases**, and zero failures; individual skip records cross-check those totals. The receipt preserves every individual skip line. Opt-in native UI/live proofs remain skipped, and no installed-app or live-account validation is implied. This is normal-profile hosted qualification; full-profile hosted execution and nightly execution are not proved here.

The transferred compressed archive is **1,091,455,335 bytes** (about 1.09GB); uncompressed `.build` payload **3,764,789,311 bytes** (about 3.76GB), 22,022 entries. This is a whole-build handoff, not application bundle size. Outer upload ZIP is 1,098,222,449 bytes, artifact ID `12582012303`. Archive SHA256 `4e10fd692620c3b6cadcc78dd22ef78f2047daf0350385c8dc6761f520017799` and required manifest SHA256 `f035b43ba33d3a5501d9b34b449afee09ff21bf4bc3c1a738cffa430bee29420` match both workers' restore evidence. No artifact was re-downloaded for this report.

## Cleanup and bounds

All three fixture wrappers explicitly log removal and verified absence; all three transfer cleanup steps succeed. Worker restored-build cleanup is on the successful source-bound `finally` path: it checks exact directory identity, removes the restored tree and requires absence before summary/step success. It has no dedicated duration. The last-attempt-to-summary intervals (1.506702s / 2.383284s) are upper bounds containing cleanup and bookkeeping. Fixture-wrapper tails after the harness total line are 7.802273s / 0.177902s / 0.414447s; they also are not isolated deletion timers. API transfer cleanup durations 1s/0s/0s have one-second resolution; zero does not mean no work. Existing short artifact retention and containment policies remain in the qualified source.

All three macOS jobs exceed the repository's 390s performance target: 890s/770s/816s. One completed run establishes no median or p90. Qualification succeeded; the latency target remains unmet.

## Historical comparison, unpaired

Owner-supplied completed normal run `40111837084` used 49.6333 macOS runner-minutes and a longest macOS job of 26m27s, with two cache misses. This run is numerically **8.366633 fewer runner-minutes** (about 16.86% lower against the rounded reference), while the macOS dependency path is **1m59s longer**. These are unpaired observations, **not controlled savings**. The current producer restored a prior-source-prefix SwiftPM cache and saved a new source key; source revision, image rollout, cache state and runner load are not paired. The receipt preserves observed cache keys. Neither this one cache restore nor the old misses establishes long-term cache effectiveness.

Current harness test-build sum is 622.5s versus historical 783.8s + 810.8s = 1,594.6s; current execution summary sum is 1,250.8s versus historical 661.9s + 509.9s = 1,171.8s. Those raw totals include boundary/cache/load differences and are not causal estimates. PR41's product slimming and consumed cleanup patch require their own integrated qualification and source/test/app-size/build comparison.

## Durable evidence

- [Machine-readable receipt](receipt.json), SHA256 `88536d840604e4a00438c4f037a3c7556ecf1aa9ecb2dd68ac302d2e2c0daa1a`; [checksum](receipt.sha256).
- [Single completed jobs/steps response](completed-jobs.json), SHA256 `b66dd460e4881a3a7a36650854bdc27c6a53c7cf051abd1cbb1165791fcd0a1c`.
- [Offline derivation](derive_receipt.py); it performs no network/native commands or Git mutation. All raw log paths, hashes, line references, phase boundaries, source helper hashes, test/skip identities and timing definitions are bound in the receipt.
- [Producer](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449/job/121034849021), [shard 0](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449/job/121037780364), [shard 1](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449/job/121037780442).

Only this untracked task-owned evidence directory changed. The qualified source/index/remote and nine residual paths, frozen patch bytes and 05:00 America/New_York schedule remain untouched. The schedule remains source-only until default-branch integration; root owns PR41 qualification and merge coordination.
