# A6 findings (worktree wt/a6 at fd0f4d69d; nothing in the repo edited). effort=xhigh

## A6-1 medium, Jones code, confirmed on real source (Linux), deletion end traced
Claim: managed Codex home cleanup treats "fleet binding present but unreadable/unparseable" as "no fleet", so it can delete a login a fleet alias still uses.
Where: Sources/CodexBar/Jones/JonesManagedCodexHomeRetention.swift:27 `discoverHomePaths() ?? []`; JonesCodexFleetPromotionAdmission.swift:10-13 maps .unavailable and .missing both to nil.
Deletion: ManagedCodexAccountService.swift:345,351,367 -> :376 -> :384 removeItem; CodexAccountPromotionExecution.swift:204-206.
Trigger: ~/.codex-t3/<alias> symlinks into a managed home, and auth-fleet-binding.json has a new key, mode other than 0600, or a read error; user removes/reauthenticates that managed account.
Proof (n6/ret, real CodexFleetProfileDiscovery.swift + real retention file, synthetic home):
  valid binding: retains=true
  one new top-level key: unavailable("Fleet binding is invalid") retains=false
  mode 0644: unavailable("Fleet binding cannot be read safely") retains=false
  missing: missing retains=false
Contradicts docs/codex.md:121-124. Same shape: JonesCodeProviderDiscovery.discover() returns empty Profiles for unreadable/corrupt settings.json.
Fix (~10 lines + test): when discovery is .unavailable, retain. Cost: an orphaned directory. Test process always gets .unavailable, so inject it.
Related low: CodexAccountPromotionService.swift:320 builds the executor with default retention, without settings.codexProfileHomePaths (CodexbarApp.swift:86 adds them for the other path). Only reached in a raced import repair.

## A6-2 low, Jones code, reproduced; patch ready n6/a6-installer.patch
Claim: a second installer/preflight/prune started during a live install says pending_transaction ("reconcile...") instead of documented busy.
Where: Scripts/jones_install_app.py:1184 state.load before state.lock. Docs INSTALL-AND-UPDATES.md:188, :298.
Proof: n6/conc.py: pending_transaction at all 7 journal phases, busy only at "complete". With patch: busy everywhere. New test fails before ('pending_transaction' != 'busy'), 74/74 pass after.

## A6-3 low, Jones code, reproduced: interrupted/full-disk FIRST install leaves half-made recovery dir
Where: jones_install_app.py:650-658 (mkdir, owner.json, lock not atomic). Every later run refuses manifest/unknown_state; nothing installed, old app intact.
Proof: 18 of 2596 SIGTERM points; 5 of 77 ENOSPC points. Only first ever install per target.

## A6-5 low, Jones code, reproduced; in patch
Claim: corrupt deflated symlink entry -> uncaught zlib.error traceback, exit 1, no JSON. jones_install_app.py:514 archive.read, :1378 except list. Docs promise one JSON object. Target intact.

## A6-7 low, UPSTREAM: compile_and_run.sh cleanup trap removes a lock it does not own. Report only.

## A6-8 low: docs/jones/IDENTITY.md lists 11 removed source files (Antigravity, CloudSync, Copilot/Kimi/MiniMax/Synthetic/Zai stores, UserProviderPlugins); docs/sparkle.md says Sparkle 2.8.1, Package.swift:86 is from 2.9.3.

## A6-9 low: test gaps from dropping one guard at a time (mut-*.log)

## Ruled out
- Installer never lost the working copy, never false success: SIGTERM at every line: install 2596, install2 4017, prune 2732, restore 2705 points; ENOSPC at every write in the 4 modes. install2prune pending.
- Truncated/HTML archive -> failed io_or_archive exit 3; flipped byte -> refused hash exit 2.
- A6-6 shared packaging concurrency group: 0 cancelled runs in the last 100 of workflow 393361424; not a finding.
- release-cli.yml: Jones release cannot run upstream publishing jobs (guard on build-cli).
- 9 portable shell tests + 6 Python suites pass on host.
- A6-7 reproduced with extracted lines 158-192 (n6/lk/run.sh): second run prints "Another agent is compiling; re-run with --wait", exits 0, removes the first's lock; a third then acquires it while the first still runs.

## Update
- A6-1 patch drafted, not applied: n6/a6-1.patch (4 files, incl. macOS test NOT RUN). Parses, swiftformat clean. Scratch proof with patched file (n6/ret2): both unavailable cases now retains=true, missing still false.
- A6-1 extra gap: settings.codexProfileHomePaths (CodexSettingsStore.swift:103) returns only Jones Code homes when Jones Code has a Codex row, so explicit codexProfileHomePaths in config.json are then not protected from cleanup, contrary to CodexbarApp.swift:83 and docs/codex.md. Traced, not run.
- install2prune SIGTERM run done: 6081 points, target never missing, no false success.
- Mutation: installer 103 of 316 guard mutants survive; candidate_artifact 37/81; update_metadata 3/26; harness 48/62 (native-only); package_app.sh 26/40; verify_packaged_app_launch.sh 6/9.

## Final
- a6-installer.patch now = A6-2 + A6-5 fixes + 6 tests (79/79 pass patched; unpatched exactly the busy test fails and the corrupt-link test errors; each new guard test catches its removed guard). a6-1.patch separate. Both `git apply --check` clean on wt/a6.
- identity_drift and target_changed guards: untested but backed by other checks, no test proposed.
- Read rest of release-cli.yml, verify_packaged_relocation.sh, release_artifacts/dsym/checksum scripts: nothing worth fixing.
