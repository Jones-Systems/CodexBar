# A5 status at pause (cost scanning, cost store, CLI and its web server)

effort=xhigh. Paused by order of M Jones while tracing the root cause of A5-1. No fix and no test has been written.
Worktree `wt/a5` is detached at origin/main fd0f4d69d with no source changes (only `.build/` products). Nothing was pushed.
Everything below ran on Linux with synthetic homes. macOS code and the macOS test suite were not run.
Earlier notes: `findings.md` in this directory. Scripts: `tools/`.

## A5-1: Codex cost total freezes for the rest of the day (HIGH, reproduced, not fixed)

Claim: once a forked Codex session's parent rollout is not on disk, `codexbar cost` keeps printing the old Codex report until
the next local midnight. New usage in every other session is missing from the total.

- Code: `Sources/CodexBarCore/Vendored/CostUsage/CostUsageScanner.swift`
  - 5988-5993: `catchUpPending` is true while any file has buffered fork lines, and that keeps `codexPreviousReport`.
  - 6034 (and `codexPreviousReport`, 5513): while pending, the saved previous report is returned instead of the live one.
  - 1533: a parent that discovery could not find gets the key `missing|<id>|discovery|<generation>`.
  - `CostUsageStore+ReadView.swift:41` and `CostUsageStore+CodexCache.swift:776` use the same pending test.
- Origin: upstream code (commits of Aug 2026), not Jones code. It affects us: it hits forks and context-forked subagents.
- Reproduce: `python3 tools/missing_parent.py delete` (script copied at the end). It scans once, deletes the parent, then adds
  4 x 5000 tokens to an unrelated session.
  - Seen: total stayed 21050 and `updatedAt` stayed at the first scan after all four additions, with or without `--refresh`.
  - With a fresh cache the same files gave 40000, then 45000 after another 5000.
  - Text output says "Cost history is incomplete while the local scan catches up."
- Duration: clock shifted with `tools/ft.so`: still 21050 at +1 h and +12 h, 40000 at +24 h and +48 h.
  After midnight totals move again, but `historyCoverageIsEstablished` was still false at +48 h.
- Other triggers that froze the total: a new fork whose parent was never saved (`tools/missing_parent_never.py`), the same for a
  subagent with `source.subagent.thread_spawn` plus `forked_from_id`, and such a fork with no usage at all (`tools/badfile.py`).
  A subagent without `forked_from_id` was fine.
- Not checked: the app. It reads through the same store, but its time-limited path (`bypassScannerDebounce` plus
  `advanceCodexScanCatchUp`) was only read, not run.
- Fix idea (untested): leave `catchUpPending` alone, because the existing test `removed fork files do not strand discovery in an
  existing store` expects it to stay true with an unresolved sibling. Drop `codexPreviousReport` when the only pending files are
  forks whose key starts with `missing|`.
- Half done: I was about to read the `lookback_state` and `scan_metadata` rows of the reproduced store, to learn whether
  `hasKnownBoundedWork` or `codexActiveLookbackState` also stays set. That command did not run.

## Smaller findings

- A5-2 (medium, reproduced, upstream): a day that mixes a priced and an unpriced model shows a total with no notice, and JSON
  `coverage` says `priced: 1, unpriced: 0`. Example `homes/sc_mix_unknown`: claude-sonnet-4-6 plus claude-opus-9 prints
  "$0.00 · 220 tokens". A day with only unpriced models correctly prints a dash.
  Code: `CostUsageModels.swift:472` (`coverageCounts`), text in `CLICostCommand.swift` (`renderCostText`).
- A5-3 (speed, measured before only): warm `cost --provider codex` takes about 3.1 s with 1500 rollouts (45,000 rows, 23 MB store);
  cold 8.7 s. Claude: 9.4 s cold, 1.0 s warm with 2500 files. `--version` 14 ms. In 30 stack samples of the warm Codex run,
  22 were in project breakdowns and 9 in `trimmingCharacters`, 5 of those from `CostUsageCustomPricing.rates`, which normalises the
  model name even when there are no custom prices. Ideas, neither tried: return early when `entries` is empty; skip project
  breakdowns when the text output does not print them.
- A5-4 (low, reproduced, upstream): the first cold scan of a fork of a fork misses its tokens and says "incomplete". The next real
  scan is correct. A repeat within the 60 s debounce, without `--refresh`, still shows the short total.

## Leads, not proved

- `scan_metadata.priorityMetadataKey` was `missing:/root/.codex/logs_2.sqlite` although HOME and CODEX_HOME pointed elsewhere.
  The priority-tier database path may ignore CODEX_HOME. Start at `CodexPriorityDatabasePath.swift`.
- `CostUsageStore+Retention.swift` `enforceBudgets` (Jones, 0ce9c1a87): no vacuum when only free pages push the file over the
  256 MiB cap. From reading only.
- C3, C4 and C6 to C10 from my first notes (session time zone, docs that differ from behaviour, mistyped
  options, SQLITE_CANTOPEN rebuild, slow offline price refresh, day rollover rescan) were not tested.

## Ruled out

- Token and dollar totals matched an independent calculation on homes of 400 and 4000 files, both providers.
- Append-only logs read in pieces matched a fresh scan in 200 random cases (one mismatch with the truth was my generator's
  future timestamps).
- 250 random fork cases (forks of forks, archived files) matched a fresh scan and the truth once the scan had settled.
- Random deletes, archives, copies and `--days` changes: 8 of 120 and 12 of 500 seeds differed. In the 8, already-read bytes had
  been rewritten. Of the 12, most had a truncated file; 5118, 5140 and 5433 had a fork holding more history than its parent
  file, which I judged unrealistic. 5023 led to A5-1. The others were not traced one by one.
- Claude: copied transcripts on resume, subagent duplicates, 1-hour cache writes, dated and Bedrock model names are right. Unknown
  models get no price, not $0. Empty, garbage, partial, CRLF and 30 MB-line rollouts do not block a scan.
- Server basics on 127.0.0.1: `/`, `/health`, `/usage`, `/cost` 200, unknown path 404, dashboard 401 without a token.

## Next steps

1. A5-1: finish the root cause, add a failing Linux test for the CLI path and the time-limited path, have another agent try to
   disprove it, then fix. Copy the `CostUsage*` macOS tests into a scratch target on Linux to check the fix against them.
2. Measure A5-3 with the early return, and decide on A5-2.
3. Check the priority database path and the retention lead.
4. Web server tests, store tests (busy, corrupt, read-only, disk full, query plans),
   JSON and TOON escaping, mistyped options, help and docs against behaviour, `cards`, `sessions`, `dashboard`.
5. Not read yet: most of `CostUsageScanner.swift`, Pi scanner in full, `CodexLocalProject*`, `CodexModels*`, `CodexThread*`,
   `CurrencyExchange`, `UsageFormatter`, `UsagePace`, most CLI renderers, `mimo-usage.py`, the crash probe.
6. Clean up: `n5/homes` (about 400 MB and more), `n5/swiftlibs`, `n5/pmp.*`, `wt/a5/.build/rel5`.

## Reproduction script for A5-1 (`tools/missing_parent.py`, needs `tools/hb`)

```python
import json,os,shutil,subprocess,datetime as dt,sys
S='/tmp/claude-0/s/709415252679/scratchpad/n5'; H=S+'/homes/mp'; now=dt.datetime.now(dt.timezone.utc)
MODE=sys.argv[1] if len(sys.argv)>1 else 'delete'
iso=lambda t:t.strftime('%Y-%m-%dT%H:%M:%S.000Z')
def ev(t,n,tot): return {'timestamp':iso(t),'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':dict(input_tokens=tot,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=tot),'last_token_usage':dict(input_tokens=n,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=n)}}}
def meta(t,i,f=None):
    p={'id':i,'timestamp':iso(t),'cwd':'/nope','originator':'codex_cli_rs','cli_version':'0.99.0','source':'cli'}
    if f: p['forked_from_id']=f
    return {'timestamp':iso(t),'type':'session_meta','payload':p}
tc=lambda t:{'timestamp':iso(t),'type':'turn_context','payload':{'turn_id':'t%d'%t.timestamp(),'cwd':'/nope','model':'gpt-5.5'}}
def path(t,i): return f"{H}/.codex/sessions/{t:%Y/%m/%d}/rollout-{t:%Y-%m-%dT%H-%M-%S}-{i}.jsonl"
def app(p,ls):
    os.makedirs(os.path.dirname(p),exist_ok=True); open(p,'a').write(''.join(json.dumps(l,separators=(',',':'))+'\n' for l in ls))
def show(tag,*a,refresh=True):
    r=subprocess.run([S+'/tools/hb',H,'cost','--provider','codex','--format','json',*(['--refresh'] if refresh else []),*a],capture_output=True,text=True); p=json.loads(r.stdout)[0]
    print(f'{tag:38}','total',p['totals'].get('totalTokens'),'established',p['historyCoverageIsEstablished'],'unmetered',p['coverage']['unmetered'],'updatedAt',p['updatedAt'][11:],[(d['date'][5:],d.get('totalTokens')) for d in p['daily']])
shutil.rmtree(H,ignore_errors=True)
P,C,D=('00000000-0000-4000-8000-00000000000%d'%i for i in (1,2,3))
h=dt.timedelta(hours=1); d=dt.timedelta(days=1)
tp=now-5*d; app(path(tp,P),[meta(tp,P),tc(tp),ev(tp,1000,1000)])
tcx=now-4*d; app(path(tcx,C),[meta(tcx,C,P),meta(tcx,P),tc(tcx),ev(tcx,1000,1000),tc(tcx+h),ev(tcx+h,50,1050)])
td=now-3*d; app(path(td,D),[meta(td,D),tc(td),ev(td,20000,20000)])
show('parent present'); show('again')
if MODE=='delete': os.remove(path(tp,P))
show('parent deleted'); show('again')
for i in range(1,5):
    t=now-dt.timedelta(minutes=50-i*10); app(path(td,D),[tc(t),ev(t,5000,20000+5000*i)]); show(f'other session +5000 (expect {21050+5000*i if MODE!="delete" else 20000+5000*i}+)')
import time; show('no --refresh',refresh=False)
subprocess.run([S+'/tools/hb',H,'cost','--provider','codex'])
if len(sys.argv)>2: raise SystemExit
shutil.rmtree(H+'/.cache'); show('fresh cache'); show('again')
t=now-dt.timedelta(minutes=2); app(path(td,D),[tc(t),ev(t,5000,45000)]); show('fresh, other session +5000'); show('again')
```

`tools/hb`:
```bash
#!/bin/bash
# hb HOME args... : run release CLI on the host with an isolated home
S=/tmp/claude-0/s/709415252679/scratchpad
H=$1; shift
exec env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=$H CODEX_HOME=$H/.codex CLAUDE_CONFIG_DIR=$H/.claude XDG_CACHE_HOME=$H/.cache XDG_CONFIG_HOME=$H/.config XDG_DATA_HOME=$H/.local/share TZ=${TZ_OVERRIDE:-America/New_York} CODEXBAR_DISABLE_KEYCHAIN_ACCESS=1 LD_LIBRARY_PATH=$S/n5/swiftlibs $XENV $WRAP ${BIN:-$S/wt/a5/.build/rel5/release/CodexBarCLI} "$@"
```
