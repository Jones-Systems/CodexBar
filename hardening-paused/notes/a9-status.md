# A9 status at pause (2026-12-25T08:01:05Z)

Worktree: /tmp/claude-0/s/709415252679/scratchpad/wt/a9
Branch: cloud/harden-20261225-codexbar-ci (local only, never pushed), from fd0f4d69d, HEAD f5cddb845
Findings and evidence: /tmp/claude-0/s/709415252679/scratchpad/n9/findings.md (sections marked CORRECTION replace earlier numbers).

## Six approved fixes
1. A9-5 mutation probe 04 + lint runs --check-apply: COMMITTED f7b2f4bd7
   - lint check_mutation_probe_runner: rc=1 before repair (10/11 apply), rc=0 after (11/11), 9 tests OK. check_fast_docs_and_shell OK.
   - Mutant killed on Linux: ProviderPayloadCorpusTests fails with 4 issues; baseline passes. That run used a sed edit; the committed patch gives a byte-identical file (same SHA-256).
2. A9-7 build_jobs.py in-progress record inside the try + test: COMMITTED f5cddb845
   - New test failed before (1 failure, 1 error), passes after: 62 tests OK through lint check_build_jobs. test_package_build.py: 15 tests OK. Not run on macOS.
3. A9-6 make test-tty through Scripts/test.sh --command: EDITED, UNCOMMITTED (Makefile, 1 line)
   - With a fake swift on PATH: fixture variables UNSET before, set after. Real TTYIntegrationTests not run (macOS only). Needs only a commit.
4. A9-8 path gate for Tests/CodexBarTests/Fixtures/Scripts/: NOT STARTED
5. A9-9 orphaned checks in a fast lint group; test_fixture_scratch_parent.py:692 count: NOT STARTED
6. A9-10 docs (Linux lint sentence in docs/DEVELOPMENT.md, not AGENTS.md; qa-test pkill -> normal quit of the exact app): NOT STARTED

## Waiting on A4's verdicts, do not touch yet
CLIEntryTests in no CI job, slow /exit fakes, SwiftFormat timing, shard weights (candidate: n9/weights.candidate.json, made by n9/record.py).

## Next steps on resume
- Commit 3, then do 4, 5, 6 as separate commits, test first; run lint check_ci_path_gate, the changed fast group and check_fast_docs_and_shell.
- 5: see first whether the count check can be made independent of the number without weakening it. Leave docs/jones/** alone.
- Commit trailers: the two lines the lead gave.

## Left running
Nothing. No container or background job of mine is active. The warm .build (854 MB) stays in the worktree.

## Uncommitted files
 M Makefile
