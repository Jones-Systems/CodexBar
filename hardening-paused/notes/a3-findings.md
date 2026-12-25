# A3 findings (saved as I go). effort=xhigh

## Candidates (status noted)

### A3-1 (medium-low) ConfigFileWatcher ignores an outside edit that returns config.json to the bytes the app last wrote
- `Sources/CodexBar/Sync/ConfigFileWatcher.swift` processChange() + noteAppWrite(): `expectedAppWriteHash` is never cleared or moved on
  after an outside change was reported. UPSTREAM code (01b6dad78, Peter Steinberger).
- Trigger: app writes/loads content A (hash noted, also at start in SettingsStore+ConfigPersistence.swift startConfigFileWatcher).
  `codexbar config disable --provider claude` -> B -> app reloads B. `codexbar config enable --provider claude` -> A again (byte identical,
  same encoder pretty+sortedKeys) -> hash == expected -> treated as own write -> ignored. App memory stays B, file says A; the next
  settings change in the app writes B back over A (lost update).
- Proof: trace so far. TODO: scratch simulation + macOS test (not runnable here).
- Fix: remember last seen hash; ~5 lines.

### A3-2 (low-medium) same file: change during the 50 ms gap between cancel and re-arm is missed
- After .rename/.delete the source is cancelled and arm() runs 50 ms later without comparing content. vim-style save (rename original away,
  create new, write) can fire the event while the file is missing or half written; processChange returns, re-arm sees no further event.
- Fix with A3-1: call processChange() after arming (safe only with "last seen hash" logic).

### A3-3 (low) TTYCommandRunner.runWhich (upstream) `try? proc.run()` then waitUntilExit() on a process that never launched
- `Sources/CodexBarCore/Host/PTY/TTYCommandRunner.swift` runWhich. Trigger: /usr/bin/which missing (minimal Fedora/Arch containers). TODO test.

### A3-4 (low) Claude/TTY capture: strict UTF-8 decode of whole capture -> `.timedOut` when the first or last bytes split a character
- ClaudeCLISession.captureExclusive `String(data: buffer.data, encoding: .utf8)`; drainOutput() just before the command can end in the middle of
  a box-drawing character. TODO test.

### A3-5 (low) FileLogSink: 10 MB limit checked only when the file is opened; write uses throwing-by-exception FileHandle.write (ENOSPC crash). Upstream, opt-in.

### A3-6 (to check) SpawnedProcessGroup.terminateSynchronously: first pass always asks descendantPIDs(of: pid) even after the root was reaped (PID reuse).

### A3-7 (to check) SpawnedProcessGroup.terminate(grace:) polling with `try? await Task.sleep` spins when the caller is cancelled. Check whether it has callers at all.

## Ruled out so far (Linux stress, A3ScratchStress)
- 960 short children, 16 at once: 1.1 s, descriptors 20->20, threads 7->7, no zombies, no wrong output.
- 60 MB output: capped at 1 MiB, stderr intact. Endless `yes` with 1 s timeout: ends at 1.41 s.
- Child ignoring TERM: 1.43 s, nothing left over. stdout closed early: exit code kept; hang after closing: timed out at 1.40 s.
- setsid-escaped descendant: killed on timeout. Grandchild holding stdout: returns after 1 s (by design).
- ConfigStore: unreadable file is moved aside, put back when the write fails.

## Update 2 (after resume)
### A3-3 CONFIRMED, raise to MEDIUM: Linux CLI crashes (SIGILL, exit 132) when codex is not found and /usr/bin/which is missing
- `Sources/CodexBarCore/Host/PTY/TTYCommandRunner.swift` runWhich (upstream 2025-11): `try? proc.run(); proc.waitUntilExit()`.
- Path: CodexExecutableResolver.swift:36 `?? TTYCommandRunner.which(executable)` (every codex RPC without an installed codex); ProviderVersionDetector.swift:227.
- Proof with the real debug CLI in swiftbox: which present -> "Error: No available fetch strategy for codex." exit 1; after `rm /usr/bin/which /bin/which`
  -> "*** Program crashed: Illegal instruction" exit 132, both --source cli and auto. Scratch program n3/which/main.swift crashes the same way.
- macOS: /usr/bin/which always exists; only a failed spawn (too many open files) reaches it, there an NSException.
- Fix: `guard (try? proc.run()) != nil else { return nil }` (1-2 lines).

### A3-4 CONFIRMED (low-medium): one split character at either end of a Claude/TTY capture throws away the whole answer as "timed out"
- `ClaudeCLISession.swift` captureExclusive end: `guard !buffer.data.isEmpty, let text = String(data: buffer.data, encoding: .utf8) else { throw .timedOut }`;
  start of buffer is whatever follows drainOutput() (2.0 s after launch, while Claude's box-drawing screen may still be painting).
  `TTYCommandRunner.swift` run(): `let text = String(data: buffer.data, encoding: .utf8) ?? ""` -> empty -> .timedOut (Claude login, --version), and Codex path same.
- Proof (TestsLinux/A3ScratchSession.swift, fake CLI): split=false ok "Account: ok done"; split=true ERROR timedOut although the answer was complete.
  tty split=false ok "https://example.test/login" deadlineExceeded; split=true ERROR timedOut (login link lost).
- Fix: `ProcessPipeCapture.decodeUTF8(buffer.data)` (existing helper, lossy) in 3 places. Lines are upstream; ClaudeCLISession.swift is a file Jones works on.
- TODO: measure how often with a TUI that paints 8 KB frames.
### Ruled out
- Random cancellation 200 runs: descriptors 20->20, no zombies.
- A3-6: second terminateSynchronously after reaping happens at most ~0.4 s after the first (PathEnvironment.swift:815), PID reuse not realistic.
- A3-7: terminate(grace:) / terminateResidualProcesses have no production callers (tests only) -> not a live problem.
- Watchdog: after the child is reaped in the TERM grace, group members that ignore TERM are not SIGKILLed. Same as upstream before; hooks and MCP are off in probes. Low, note only.
