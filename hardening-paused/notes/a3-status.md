# A3 status at pause (owner's order, 2026-12-25). effort=xhigh
UNFINISHED sweep. No fix applied, nothing committed. Details and proof also in n3/findings.md.
Worktree: wt/a3, only change is two untracked scratch files: TestsLinux/A3ScratchStress.swift, TestsLinux/A3ScratchSession.swift (not for delivery).

## What I was doing
Stress run of ShellCommandLocator.runShellCommand on Linux (1500 commands, 6 threads). It was progressing but slowly: 0 live children, threads parked
in futex waits. Suspicion, NOT proven: end-of-file is not reported on Linux through FileHandle.readabilityHandler, so each login-shell lookup pays the
0.4 s + 0.6 s waits in PathEnvironment.swift (~813-816). I stopped the run; no result.

## Findings so far (none has been cross-checked by another agent)
- A3-3 MEDIUM, confirmed: `TTYCommandRunner.runWhich` (TTYCommandRunner.swift:1356-1357, upstream) does `try? proc.run()` then `waitUntilExit()`.
  With codex not found and /usr/bin/which missing the Linux CLI crashes. Real debug CLI, `usage --provider codex --source cli|auto`:
  which present -> "Error: No available fetch strategy for codex." exit 1; which removed -> "Program crashed: Illegal instruction", exit 132.
  Fix: `guard (try? proc.run()) != nil else { return nil }` (1-2 lines). Same pattern in ClaudeUsageFetcher.swift:1608 and 1626, but those two
  private functions have no callers there (other agent's area).
- A3-4 LOW-MEDIUM, confirmed: a character split at the start or end of a capture makes a complete answer fail as "timed out", because the whole buffer is
  decoded strictly. ClaudeCLISession.swift end of captureExclusive; TTYCommandRunner.swift run() (generic and Codex paths).
  Fake CLI: split=false ok "Account: ok done"; split=true ERROR timedOut. PTY: split=false ok with link; split=true ERROR timedOut.
  Fix: existing ProcessPipeCapture.decodeUTF8 in 3 places. How often it happens in practice is NOT measured.
- A3-1 MEDIUM-LOW, trace only: ConfigFileWatcher.swift (upstream) keeps `expectedAppWriteHash` after an outside change. `config disable` then
  `config enable` from the CLI returns the file to the bytes the app last wrote; the app ignores it and stays on the old value, and its next save
  overwrites the file. Fix: remember the last seen hash (~5 lines). macOS-only: no test written or run yet.
- A3-2 LOW-MEDIUM, trace only: same file, a change inside the 50 ms gap between cancel and re-arm is missed (editor that renames, then writes).
  Fix: check content again after re-arming, together with A3-1.
- A3-5 LOW, read only: FileLogHandler.swift checks the 10 MB limit only when it opens the file, and uses the non-throwing FileHandle.write. Upstream, off by default.
- Note, low: ClaudeWatchdog main.swift does not SIGKILL group members that ignore TERM once the child itself was reaped. Same as before the Jones change.

## Ruled out
- SubprocessRunner: 960 short children (fds 20->20, threads 7->7, no zombies); 60 MB output capped at 1 MiB; endless output, TERM-ignoring child, early-closed
  stdout and a setsid child all end about 1.4 s after start with a 1 s timeout; 200 random cancellations (fds 20->20, no zombies).
- terminateSynchronously after reaping: second call at most ~0.4 s later, PID reuse not realistic. terminate(grace:)/terminateResidualProcesses: tests only.

## Read end to end
SpawnedProcessGroup, SubprocessRunner, ProcessPipeCapture, RPCChildProcessTeardown, BoundedOutputBuffer, PosixSpawn*, BoundedTaskJoin, TTYCommandRunner,
ClaudeCLISession, watchdog main, AntigravityCLIRunner, PathEnvironment, CodexExecutableResolver, UnreadableSavedFile, Config store/model/coding, ConfigFileWatcher,
SettingsStore+Config*, Logging, ProviderHTTPClient, ObservabilityHub, TestFixtureScratch, TestLiveAccess, TestProcessSafety, DarwinProcessEnumerator, LocalAgentSessionScanner.
Not reached: RemoteSessionFetcher, SessionWindowFocuser, AgentSessionsStore, AgentSession, CodexBarConfigValidation, TTY stress, HTTP response size limits.

## Next steps when resumed
1. Time single runShellCommand calls on Linux (stdout only, both, none) to prove or drop the 1 s suspicion; then rerun shell and TTY stress.
2. Measure A3-4 with a fake TUI painting 8 KB box-drawing frames during the drain.
3. Simulate A3-1/A3-2 in a scratch program and write the macOS test in Tests/CodexBarTests/ConfigFileWatcherTests.swift (cannot run here).
4. Read the files not reached, then send the full report; fixes only after another agent has tried to disprove the findings.
