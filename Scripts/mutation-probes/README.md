# Hand-crafted mutation probes

Each `.patch` file inverts one load-bearing guard in product source. A probe shows that the tests
named in its `Killed-By` header actually detect the defect the guard prevents. These probes are a
small, curated starter set, not generated mutation testing.

| Probe | Category | Guard under test | Killed by |
| --- | --- | --- | --- |
| `01-refresh-admission-constrained-precedence` | refresh admission | Low Power Mode or thermal pressure alone throttles refresh | `AdaptiveRefreshPolicyCoreTests` |
| `02-refresh-cancellation-shared-waiter` | cancellation | One cancelled waiter does not cancel a shared refresh | `ProviderRefreshCoordinatorTests` |
| `03-refresh-generation-invalidation` | generation-guarded publication | Invalidated refresh generations can no longer publish | `ProviderRefreshCoordinatorTests` |
| `04-claude-cli-weekly-only-admission` | provider parsing (#56) | Weekly-only Claude `/usage` panels still parse | `ProviderPayloadCorpusTests` |
| `05-claude-cli-truncated-session-label` | provider parsing (#61) | A truncated `Curretsession` heading is still the session | `ProviderPayloadCorpusTests` |
| `06-claude-oauth-duplicate-weekly-primary` | provider parsing (#56) | A weekly OAuth fallback is not shown twice | `ProviderPayloadCorpusTests` |
| `07-jones-code-denied-row-admission` | provider parsing (#57) | Denied Jones Code rows stay hidden | `ProviderPayloadCorpusTests` |
| `08-claude-account-identity-persisted-switch` | account identity | A switch away from the persisted Claude account invalidates its cached state | `ClaudeActiveAccountIdentityInvalidationTests` |
| `09-claude-oauth-quarantine-recording` | account identity | A rejected Claude credentials file stays quarantined until it changes | `ClaudeActiveAccountIdentityInvalidationTests` |
| `10-reset-backfill-expired-cached-reset` | quota window | Only a future cached reset time is backfilled | `ResetTimeBackfillTests` |
| `11-binding-cap-reset-boundary` | quota window | An exhausted binding lane stops capping at its reset instant | `MenuCardBindingQuotaTests` |

The parser probes are killed by the [provider payload corpus](../../Fixtures/ProviderPayloads/README.md).

## Probe format

A probe starts with a header block, then a blank line, then a unified diff that `git apply` accepts:

```text
Mutation-Probe: <name, equal to the file name without its numeric prefix>
Category: refresh-admission | cancellation | generation-guarded-publication | provider-parsing |
          account-identity | quota-window
Guard: <the behavior the guard protects>
Mutation: <the exact inversion>
Killed-By: <swift test --filter pattern>
```

The diff must change one `Sources/**/*.swift` file and at most four lines. Write blank context
lines as empty lines, not a lone space, so whitespace trimming cannot corrupt a probe; `git apply`
reads both forms the same way.

## Commands

```bash
python3 Scripts/run_mutation_probes.py --list
python3 Scripts/run_mutation_probes.py --check-apply
python3 Scripts/run_mutation_probes.py --run [--probe NAME ...] [--work-dir DIR] [--keep-work-dir]
```

`--check-apply` applies every probe to the committed `HEAD` tree in a temporary Git index. It never
reads or writes the working tree.

`--run` checks every probe first. It then exports `HEAD` with `git archive` into a new directory
under `--work-dir`. The default parent is `~/Library/Caches/codexbar-mutation-probes` on macOS, created
when missing, and the system temporary directory elsewhere. macOS resolves its temporary directory
under `/private`, and Foundation's `standardizedFileURL` strips that prefix only from paths that
exist. Claude credential profile identities derived from fixture paths would then shift mid-test, so
choose a `--work-dir` outside `/private`. The work directory must be outside the
repository. In that copy it builds once and runs every `Killed-By` filter unmutated. A failing or
empty baseline aborts the run with exit status 2. For each probe it applies the patch, rebuilds,
runs that probe's filter, reverts the patch and verifies the source digest. A probe passes only when
the mutant compiles and its tests fail. The run exits 1 if any mutant survives, fails to compile or
fails to apply. The copy is removed at the end unless `--keep-work-dir` is given.

Builds and tests run through the copy's `Scripts/test.sh --command`. That applies the repository's
fixture isolation and shared [compiler CPU and storage admission](../../docs/compiler-resource-limits.md).
The first build in a fresh copy is a full debug build. Run one probe with `--probe` when time or
CPU is short. Run probes serially on shared machines.

`--run` is manual and is not part of CI. `Scripts/test_run_mutation_probes.py` covers the runner
itself without Swift builds. `make check` runs it and `--check-apply`.

## Maintenance

When a source change moves or rewrites a probed line, `--check-apply` fails for that probe. Update
the probe if the guard still exists, or delete it with a reason in the pull request. A surviving
mutant is a test gap: strengthen the tests rather than weakening the probe.
