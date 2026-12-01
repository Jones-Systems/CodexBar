# Slim product completed macOS evidence — run 40186271235, original attempt 1

Authority effect: none. [PR41](https://github.com/Jones-Systems/CodexBar/pull/41) head `ba523f60b7161e70a3afd201f87d49dd2b0e37fe` passed its original producer and both shards. This report binds original job IDs `121147664261`, `121150862828`, `121150862820`; attempt-2 inherited success records are not new Mac execution. The root-supplied completed retry receipt establishes all nine checks successful at this head after only musl was rerun. This lane fetched no live retry status and made no source/index/ref/remote mutation.

The three Mac jobs total **2,400 seconds / 40.000000 runner-minutes**: producer **953s**, shard 0 **820s**, shard 1 **627s**. Queue-excluded producer → longer shard is **1,773s / 29m33s**. The Mac observed span is **29m36s**, including interjob gaps. Mac execution spans **2026-10-25 06:48:40 EDT–07:18:16 EDT**. Active job intervals are not billing-rounded or macOS credit multipliers.

## Phase measurements

| Phase, seconds | Producer | Shard 0 | Shard 1 |
| --- | ---: | ---: | ---: |
| Active job duration, API (1s resolution) | 953.000 | 820.000 | 627.000 |
| Swift internal Build complete timer | 663.860 | — | — |
| Harness test-product build, reported to 0.1s | 672.300 | 0.000 | 0.000 |
| Native host precheck | 13.805 | 11.176 | 8.158 |
| Native selected-tool preflight closure | 16.511 | — | — |
| Native postbuild host recollection | 7.971 | — | — |
| Native postbuild / staged closure | 27.215 | 26.891 | 37.177 |
| Export whole .build archive | 46.183 | — | — |
| Build-artifact upload action step | 14.000 | — | — |
| Build-artifact download action step | — | 94.000 | 57.000 |
| Inclusive restore (contains native host + staged closure) | — | 57.074 | 59.216 |
| Restore residual after subtracting native (not extraction alone) | — | 19.007 | 13.881 |
| Discovery, reported to 0.1s | 5.400 | 20.000 | 20.100 |
| Execution including restored-build cleanup, reported to 0.1s | 0.000 | 619.500 | 466.100 |
| Successful group attempt timer sum | 0.000 | 617.371 | 464.642 |
| Harness total, reported to 0.1s | 792.500 | 700.400 | 548.800 |
| Transfer-directory cleanup step, API (coarse) | 0.000 | 0.000 | 1.000 |

Rows overlap and must not be added. Worker restore includes native host plus staged closure; its **19.007057s / 13.881289s** nonnative residual includes integrity, extraction, installation and bookkeeping, not separately measured extraction. Swift internal **663.86s** and harness **672.3s** build timers have different boundaries. Summary timers are rounded to 0.1s; table padding adds no precision. Total native collection is **148.903973s / 2.481733 runner-minutes**, including both producer passes.

Upload blob log interval is **11.436810s** within a **14s** action step; download action/log intervals are **94s / 92.800433s** and **57s / 56.021207s**. These are action transfer/processing intervals, not isolated network speed tests. Producer cache restore is **32s**, locale/Swift-format step **61s**, post-cache save **23s**. Full step evidence remains in the receipt, so setup, cleanup, cache and synthetic-capture overhead stays included in total job time.

## Actual handoff, identities and tests

Exactly one producer command is `swift build --build-tests`. Both workers have **0.0s test-product build**, no build command or `Build complete!` marker, and `--skip-build` on discovery and every group; all group commands retain `--no-parallel`. This proves zero worker test-product builds, without claiming SwiftPM never parses/compiles package metadata. Both synthetic fixture wrappers and existing isolated group execution are retained in source-bound evidence.

Producer preflight is complete (**61 images / 6,238 edges**). Producer postbuild and both independently recomputed staged closures match at **85 images / 9,566 edges**, 645 misses, 844 hits and 51 process contexts. Both workers emit `status=verified`, `mode=complete-fingerprint`, with complete host prechecks before restore and successful staged verification before discovery. All producer/worker identity fields match exactly: same run/attempt/source/profile/package/lock/workflow/workspace/toolchain/architecture and image **`20261021.0445.8`**. No exact-image fallback occurred. Native/artifact helper source hashes equal PR40's; this run does not add a different-image proof, which PR40 already demonstrated.

The jobs API binds PR head `ba523f60b7161e70a3afd201f87d49dd2b0e37fe`; actual GitHub PR merge checkout/artifact revision is **`2890af4f9bbe6e7d7c03d524c43ade5b33a07ac1`**. The artifact identity and every evidence event agree on that merge revision. The synthetic merge object is unavailable locally, so helper hashes bind exact PR-head source, without claiming an independently compared merge tree. Package and profile source hashes independently match artifact identity. Toolchain ID `ba0d494e3bd99ca718c3b866478aecef3929bd982e54bdcc30bc90259845ac4f`. The receipt retains every identity field and all source/artifact hashes.

All three complete discovery ID arrays match exactly: **6,675 unique IDs**, SHA256 **`bd61847f9e6d463434bd2372ccf2b8e385bd9d927a9c37d72220e08c82bbe89b`**, independently recomputed. Normal execution partitions **677 selectors** disjointly: **340 / 337**, with selection digests **`ea7512d1504588ffad53a96e01553d1dc721f020ef63faed537eee1ed7ed4e78`** and **`133dee3c1da8247e020c039c3456a6f18290835a4bce119982b103dd3f71ec08`**. The full discovery IDs and every selection/group are retained. All **85 + 85 = 170 groups** match attempted selectors and pass first attempt with exit 0: **zero failed attempts, retries, recovered groups or timeouts**. All 170 Swift Testing summaries pass, with no zero-test group summary.

Swift Testing reports **3,368 / 3,188 tests** (6,556 total) under its parameter/skip reporting semantics; these are not a unique executed-ID count. There are **five explicit Swift Testing skips (1 / 4)**, including opt-in proof/live and race cases. XCTest reports **66 / 19 selected**, **13 / 6 skipped**, and zero failures; individual records cross-check all **19 XCTest skips**. The receipt preserves every one of the **24 explicit skip records**. Skipped native UI/live proofs remain unproved. Normal-profile hosted qualification does not prove scheduled/full/manual execution or installed app behavior.

## Artifact, cleanup and qualification bounds

Compressed whole-build archive **882,396,385 bytes (882.40 MB)**; expanded `.build` payload **2,955,657,694 bytes (2.96 GB)**, **18,280 entries**. Outer upload ZIP **889,071,562 bytes**, artifact ID **`12596605660`**. These are build/cache handoff sizes, not app-bundle or clean binary sizes. Archive SHA256 **`f80fa5d8463459caa526c54a4da4969f7489776018028c6c0f9f1e304847ec09`**; required manifest SHA256 **`56cef9702cc097032eb70efdfdca5f0ad6bf366e44561886318eb14d14804078`**; outer ZIP SHA256 **`b50c7883b10524518f7bb809b65fef5b01a3ce0bd7a35077518bf335c6c13bd3`**. Both workers' restored archive/payload and expected manifest agree. No GB artifact or raw native fingerprint was downloaded for this report; successful source-bound native verification events supply the equality proof.

All three fixture wrappers explicitly verify scratch absence; all transfer cleanup steps succeed (**0s / 0s / 1s**, coarse API resolution). Worker restored-build deletion/absence checks run in the unchanged successful source-bound `finally` path, not an independent remote disk inspection. Execution/total includes that cleanup. Last-attempt-to-summary intervals **2.045841s / 1.451750s** are cleanup/bookkeeping upper bounds; fixture-wrapper tails **10.364268s / 0.224665s / 0.261201s** are combined intervals, not isolated deletion measurements. Existing artifact retention remains one day.

Attempt 1 had only a **pre-compilation musl SDK installer Signal11** failure (root diagnosis); its aggregate correctly failed. Its queue-excluded original workflow DAG is **1,795s / 29m55s** (`changes` 15s + Mac path 1,773s + failed aggregate 7s); observed span **1,804s / 30m04s**. That DAG timing is not all-required-green latency. Root's completed attempt-2 receipt supplies a **233s** targeted musl retry and **5s** successful aggregate; inherited Mac records have exactly the original timestamps and are excluded from new work. First attempt's first active job to final successful aggregate is **2,109s / 35m09s**, including queue/manual recovery gaps, not push-to-green. The completed Mac branch plus changes and final aggregate contributes an active lower bound **1,793s / 29m53s**; a single retry-inclusive queue-excluded workflow critical path is not claimed.

Every Mac job exceeds the repository's **390s** target. One run proves no median/p90. The root owns final full-head qualification and integration; this child has no watcher or merge/install role.

## Observed comparison to qualified PR40, unpaired

Reference [PR40 run 40148474449](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449), head `951c99a96b052e1a70898e75330554403bb643b3`, uses the existing receipt SHA256 `88536d840604e4a00438c4f037a3c7556ecf1aa9ecb2dd68ac302d2e2c0daa1a`.

| Observation | PR40 | Slim PR41 | Slim minus PR40 |
| --- | ---: | ---: | ---: |
| Mac runner-minutes | 41.266667 | 40 | -1.266667 |
| Mac dependency path, seconds | 1706 | 1773 | 67 |
| Summed harness execution, seconds | 1250.8 | 1085.6 | -165.2 |
| Archive bytes | 1.091455 GB | 0.882396 GB | -0.209059 GB |
| Whole-build payload bytes | 3.764789 GB | 2.955658 GB | -0.809132 GB |
| Discovered identities | 7358 | 6675 | -683 |
| Normal selected selectors | 697 | 677 | -20 |
| First-pass groups | 175 | 170 | -5 |

Observed Mac work is **1.266667 runner-minutes lower (3.07%)**; the Mac critical path is **67s longer (3.93%)**. Producer is **63s longer**, and the longer worker **4s longer**; the longest worker changes from shard 1 to shard 0. Producer build is **49.8s longer by harness / 46.84s longer internally**. Summed harness execution is **165.2s lower (13.21%)**. Individual shard assignments change, so per-shard speed is not a paired retained-test benchmark.

Archive/payload are **209.06 MB / 809.13 MB smaller (19.15% / 21.49%)**, subject to whole-build/cache composition. These do not measure product/app size. Discovery has **763 removed + 80 added IDs**, net **683 fewer**; normal selectors **25 removed + 5 added**, net **20 fewer**. Exact set differences are in the receipt. Identity deltas are checked-in discovery/profile output comparisons, not independent coverage or source-deletion judgments.

**No causal savings or cold-build claim.** Both producers restored different prior-source prefix caches, not an exact-source warm hit or cold build. PR40 restored a source ending `a3adc5390ccbcd9903b850bb0cf6edb3873ca3c6`; slim restored `82ec5f567082ad918dde872cea4060b6c10645d4`, then saved the merge-source key. Profile/Package/source and producer image differ; runner load and downloads vary. Toolchain and lock identity match, but these runs are unpaired. Long-term cache effectiveness, controlled cold compilation and actual app-size comparison remain open evidence gaps for root synthesis.

## Durable receipt and scope

[Receipt](receipt.json), SHA256 **`bc128566764118517cc42a8f38b984041a4c4514b57420c5a982a3f202cc94ea`**; [checksum](receipt.sha256); [offline derivation](derive_receipt.py); [original attempt-1 jobs/steps](completed-attempt1-jobs.json); [bounded read ledger](read-ledger.json); [root completed qualification receipt](root-green-attempt2.json). Raw exact Mac logs are retained only in this owned evidence directory and SHA-bound in the receipt. All times displayed here use America/New_York; machine records retain UTC. Two initial CLI reads failed before capture (one confirmed terminal-escape output guard); corrected bounded data-only reads are recorded, without CI status polling.

Only this untracked task directory changed. PR40 source remains held at qualified `951c99a`, with an empty index. Nine residual paths, frozen patches and existing 05:00 America/New_York (EDT/EST) schedule remain exact. No test/build/native execution, artifact download, source/index/ref/remote/host mutation, campaign, agent/review, watcher, merge or install was started.
