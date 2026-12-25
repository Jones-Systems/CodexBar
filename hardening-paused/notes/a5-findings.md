# A5 working notes (effort=xhigh). Not for the repo.

## Measured (release build, host 4 cores, large synthetic home: 2500 Claude + 1500 Codex files, 407 MB, 45k Codex rows)
- cost codex: cold 8.7 s, warm 3.1 s. cost claude: cold 9.4 s, warm 1.0 s. startup --version 14 ms. DB 23 MB.
- warm codex stack sampling (30 samples): all 30 in buildCodexReportFromCache, 22 of 30 via project breakdowns; 8-9 of 30 in String.trimmingCharacters, 5 of those from CostUsageCustomPricing.normalizeKey (called although no custom prices exist).

## Findings (state)
- F-text-unpriced (upstream code, proved): a day mixing a priced and an unpriced model shows total without notice; JSON coverage says priced:1 unpriced:0. Home sc_mix_unknown: "$0.00 . 220 tokens", coverage unpriced 0.
- F-overlay-trim (upstream, perf, NOT YET MEASURED after fix): CostUsageCustomPricing.rates early return when entries is empty.
- F-C1 (Jones 0ce9c1a87, NOT PROVED): enforceBudgets no vacuum when only free pages exceed cap.

## Ruled out
- Totals exact vs independent generator truth on mid + large homes (tokens and USD, both providers).
- Incremental == fresh scan: 200 random append-only seeds, 0 real mismatches (seed 63 = my generator's future timestamps).
- With delete/archive/touch/copy/fork/--days changes: 120 seeds, mismatches only when a file's already-read bytes were rewritten (logs are append-only; not realistic).
- Claude resume copy, subagent dupes, 1h cache write 2x, dated ids, bedrock ids: correct. Unknown models => no price, never $0.
- LEAD fork-inc: fuzz (tools/fuzz_mut.py seeds 5118,5140,5433 without truncation; keep dirs homes/keepSEED) shows incremental scan permanently differs from fresh for forks when child contained history the parent file did not yet have on disk. Checking whether realistic (tools/fuzz_fork.py).
- LEAD trace-db path: scan metadata says priorityMetadataKey 'missing:/root/.codex/logs_2.sqlite' although HOME and CODEX_HOME pointed elsewhere -> fast/priority tier database ignores CODEX_HOME. To check.
- HTTP server on 127.0.0.1: / 200, /health 200, /usage, /cost, /nope 404, /dashboard 401 without token. OK.
- Fork fuzz (tools/fuzz_fork.py, realistic live sessions, forks of forks, archive): after convergence 250 seeds inc == fresh == truth. The mismatch in 5433/5118/5140 needs a child holding more history than the parent has on disk: not realistic, DROPPED. A cold scan with a fork of a fork needs one extra run; text says "Cost history is incomplete" (honest). 
- LEAD missing-parent (seed 5023): a fork whose parent rollout was deleted leaves scan_metadata.catchUpPending true forever and `cost` prints a frozen old report (updatedAt never moves). Reproducing minimally with tools/missing_parent.py.
- **A5-1 PROVED (HIGH, minimal repro tools/missing_parent.py)**: scan Codex once; delete the rollout of a session that another session was forked from; from then on `codexbar cost` (and the app, same store path) prints the frozen old report: +20000 tokens in another session never show up (total stays 21050, updatedAt stays at first scan), "Cost history is incomplete while the local scan catches up" forever. With a fresh cache totals do move but historyCoverageIsEstablished never becomes true. Need: root cause line, how long the freeze lasts (day rollover?), app effect, fix.
  - A5-1 duration: frozen until the next local midnight (previous report matches while its window covers today; checked with LD_PRELOAD clock shift tools/ft.so), afterwards totals move again but "incomplete" stays for as long as the fork is in the window. Root: CostUsageScanner.swift:5988-5993 catchUpPending counts a fork whose parent is settled "missing|..|discovery|gen" as pending forever; :6034 returns the previous report while pending.
  - A5-1 also hits: a new fork or a context-forked subagent (source.subagent.thread_spawn + forked_from_id) whose parent rollout never existed on disk. A subagent without forked_from_id is fine.
  - A5-1 fix idea: keep catchUpPending as is (upstream test `removed fork files do not strand discovery` asserts pending stays true with keepSibling) but drop codexPreviousReport when the only pending items are forks with a settled missing parent (CostUsageScanner.swift ~5988). Must also hold in the app's time-limited path (bypassScannerDebounce + advanceCodexScanCatchUp).
