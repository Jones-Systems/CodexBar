# Codex and Claude Product Work Note

Artifact ID: work.slim-codex-claude-product
Kind: Work Note
Authority effect: none
Owner: CodexBar product implementation coordinator

<!-- codex-section:begin work.slim-codex-claude-product#continuity -->
## Task and authority

Owner authorized actual product source removal and PR publication. Root thread
`7116f0d2-eb93-407b-9a19-08f15c670ac8` owns merge and cross-lane CI coordination.
This child does not merge or update installed apps. No sudo, credentials, live
provider probes, signing, release, deployment or tool installation is authorized.
Explicit model override: gpt-6.1-sol / max / default service tier. Initial inherited
personal_default was high_intelligence revision 8. The resumed local read observes
temporary blended_frontier_max revision 10; the explicit Sol Max task pin remains
in force and no shared preference or thread selection was changed.

Worktree: `/home/malcolmjones/.t3/worktrees/Jones-CodexBar/work-slim-codex-claude-product-20261024`.
Branch: `work/slim-codex-claude-product-20261024`.
Sole Git owner: product implementation coordinator (this child). Initial clean
HEAD `91bd5fb4af704da9181212bea636d527a058e615`, verified against live PR39.
Stack base: PR39 `work/test-value-bar-pass2-20261024`; its predecessor PR38 head
was `515334773b60c8ff278710d96738d6055ed1a2b0` before the recorded main merge. PR39's five test-removal changes and
empty review/comment results were inspected before base use. PR26 signing and
bootstrap source are excluded; any necessary same-file lifecycle edit is sent
to root as an exact boundary before mutation.

Current Graphify snapshot predates this base; use it only as a navigation hint
and verify relationships in current source. Existing research plus direct source
inspection establishes removal scope; no external provider research is needed.
Native goal ownership stays with root rather than creating a competing child goal.
<!-- codex-section:end work.slim-codex-claude-product#continuity -->

<!-- codex-section:begin work.slim-codex-claude-product#ownership -->
## Write ownership and coordination

- Core leaf: `Sources/CodexBarCore/**` and `Sources/CQuickJS/**`, excluding
  `Sources/CodexBarCore/JonesBootstrapMigration.swift` and `Sources/CodexBarCore/Jones/**`.
  Its integration test scope is `Tests/CodexBarTests/Provider*.swift`, plus
  `ConfigValidationTests.swift`, `BrowserCookieOrderLabelTests.swift` and
  `TokenAccountEnvironmentPrecedenceTests.swift` in that directory.
- App leaf: `Sources/CodexBar/**`, `Sources/CodexBarWidget/**`, `WidgetExtension/**`,
  excluding `Sources/CodexBar/CodexbarApp.swift`, `Sources/CodexBar/Jones/**` and
  `Sources/CodexBar/JonesBootstrapCommand.swift`. Its integration tests are
  `Tests/CodexBarTests/{Menu*,Status*,SettingsStore*,SessionEquivalentForecast*,UsageStore*}.swift`,
  plus `CodexBarWidgetProviderTests`, `PreferencesSelectionTests`,
  `PreferencesPaneSmokeTests`, `ShareStatsTests`, `PaceVisibilityTests`,
  `IconRendererHideCrittersTests`, `IconRendererScreenshotRenderTests`,
  `MetricTextUpdateLayoutTests`, `PredictivePaceWarningTests`, `PopupLocalizationTests`,
  `InlineCostHistoryDashboardLabelTests` and `UserFacingLocalizationCoverageTests`.
  Each named test basename includes `.swift` in the same directory.
- Coordinator: all remaining tests/fixtures, `Sources/CodexBarCLI/**`, Package.swift,
  Scripts/test_profiles.json, feature docs and these artifacts; owns cleared cloud
  and resource-smoke lifecycle hunks in CodexbarApp. Only coordinator stages,
  commits or publishes. Global test transformations finished before transferring
  the exact core/app test scopes; no coordinator writes those scopes while leaves own them.
- Initial exclusions cover `.github/**`, CI sharding/campaign scripts,
  build_jobs.py, shared harness/artifact scripts and signing/bootstrap work. Root
  transferred the 17 patch01 application paths and later the exact qualified
  PR40 source plus frozen patch02's seven paths for integration. Those paths are
  recorded in the comparison; all other CI/signing/bootstrap exclusions remain.

Both implementation leaves completed their source/test cones and returned ownership
to the coordinator. They shared this worktree with disjoint scopes, launched no
descendants, executed no tests/formatters and performed no Git mutations. Coordinator accounts for package
membership and formatter/build effects. Scratch stays in workspace-owned storage;
no /tmp data is needed. Local test starts require fresh telemetry and successful
nonblocking acquisition of
`/home/malcolmjones/.cache/test-runtime-portfolio-20261023/benchmark.lock`.
<!-- codex-section:end work.slim-codex-claude-product#ownership -->

<!-- codex-section:begin work.slim-codex-claude-product#evidence -->
## Qualified evidence and historical checkpoints

Plan: [Engineering Spec](../engineering-specs/slim-codex-claude-product.md).
Root qualified exact product head `ba523f60b7161e70a3afd201f87d49dd2b0e37fe` in
[run 40186271235](https://github.com/Jones-Systems/CodexBar/actions/runs/40186271235): all nine required checks
ultimately succeeded after a targeted musl retry in attempt 2. The original attempt-1 Mac producer/shards
were retained: 40.00 Mac runner-minutes, 29m33s DAG elapsed, both shards completing 170 groups in total with
zero worker builds, retries or timeouts. Qualified PR40 head `951c99a96b052e1a70898e75330554403bb643b3`,
[run 40148474449](https://github.com/Jones-Systems/CodexBar/actions/runs/40148474449), recorded 41.27 Mac
runner-minutes and 28m26s DAG elapsed. These CI runs are unpaired observations, not a causal speed comparison.

The separately reviewed [cold-build observation](https://github.com/Jones-Systems/CodexBar/blob/dfb3b702f88597f766b79f4fee9c1755f2c5d1ce/docs/work-notes/cold-build-size-measurement.md#qualified-hosted-observation)
in run `40199152659` compared only `91bd5fb4af704da9181212bea636d527a058e615` then qualified `ba523f60`:
expanded bundle 87.771 → 53.004 MiB (−39.61%), debug outer 620.659 → 498.384 seconds, and per-source
command total 1272.462 → 916.722 seconds (−27.96%). It is one baseline-first pair with network/load/order/
OS-page-cache confounds. Its full hashes, cold-state/cleanup proof and limits remain bound to that historical
pair; subsequent integration heads do not retarget it. No installed-app or live provider behavior is proved.

Local Swift/plutil limits remain. The child no-merge/install capsule above is historical child scope, not an
owner hold on root integration. Root owns reconciliation, current-head qualification and merge; no merge or
installation of this product head is claimed here. Spend/history and high-limit scanner/persistence proofs
remain retained; the separate fleet-measurement decision is outside this closure.

### Historical implementation checkpoints

The entries below preserve evidence and pending gates at their stated revisions. Their earlier hosted
qualification/app-size/build-time gaps are superseded by the exact qualified results above; unavailable
local native tools and revision-specific limitations remain accurately recorded.

Root cleared the cloud-only CodexbarApp edits after inspecting PR26 head
`fe03150aa02651dccd190452e2dc0105c955b4be`: its bootstrap guards are confined
to the entrypoint near lines 21–30, disjoint from cloud lifecycle/state hunks.
Root also cleared deletion of the independent obsolete plugin-resource smoke block,
without touching any Jones bootstrap admission guards. Coordinator alone removes
cloud construction/start/stop/activation and updates
local fleet-state injection, preserving bootstrap/update code. PR38 subsequently
merged as main `7c7acb59f2c49e7a217ce01455df80fb236ca602`; this child keeps
its existing PR39 stack unchanged.

Baseline at `91bd5fb4af704da9181212bea636d527a058e615`: 1201 product Swift
files / 307271 lines, 21 C/header files / 79719 lines, 1059 test Swift files /
368064 lines. Counts include source outside the normal test profile.

Root device audit (installed `72b26fb939e79c68652bf7d69aa36410d053e44b`, not
this source base) found Codex history near the existing 1500-file fixture and
usage-row volume above a 20000-row fixture, with differing windows. This supports
retaining scale proof; no private account content is used by this lane.
The 365-day dashboard catch-up request is a follow-on candidate, outside scope.

Both required local commands were attempted under the shared nonblocking lock
with fresh telemetry (CPU 20.38%, available RAM 34.05 GiB). `make check` stopped
with missing `plutil` (`ENOENT`) before any installer; `make test` stopped with
missing `swift`. Its owned fixture parent was removed and absence verified.
Swift, SwiftFormat and SwiftLint are unavailable; no tools were installed.
Normal/full profile manifest validation, documentation links and llms index
checks pass. A lexical delimiter audit found no new mismatch in the current
changed/new Swift files; it is not compiler evidence.

Root transferred the frozen sibling patch01 application scope at 2:41:56 PM EDT
on October 24, 2026 (message `codexbar-patch01-application-ownership-20261024-v1`),
confirmed the sibling freeze, and reiterated authorization at 2:52:28 PM EDT.
Coordinator verified SHA256
`8ffcef255af71270e4d555692e5e5407867c7bd8f20d8955356947c0141a649b`, the exact
17-path manifest, current branch/HEAD and a clean `git apply --check`, then applied
only patch01. The transferred paths are `.github/workflows/{ci,release-cli}.yml`,
`Scripts/{ci_path_gate.sh,install_lint_tools.sh,lint.sh,package_app.sh,regenerate-plugin-js.sh,regenerate-provider-manifests.sh,regenerate-sucrase-bundle.sh,test_test_profiles.py,test_verify_packaged_app_launch.py,test_verify_packaged_relocation.sh,transpile-plugin-ts.mjs,verify_packaged_app_launch.sh,verify_packaged_relocation.sh}`,
`docs/DEVELOPMENT.md` and `tsconfig.plugins.json`. Four obsolete plugin-tool files
are deleted. The CI workflow hunk only removes TypeScript lint installation;
packaging and relocation distinguish removed Core resources from legacy builds.
Signing/bootstrap functions, entitlements and widget provisioning remain intact.
Root additionally transferred `Scripts/test_ci_path_gate.sh` at 2:58:02 PM EDT
for the stale plugin inventory contract. The active shared-source set is empty,
and its fixture requires no remaining symlink inventory, including a fresh checkout
without a TestsPlugin directory. The five removed shared suites are
`ProviderPluginDetailsParityTests`, `ProviderPluginExtensionParityTests`,
`ProviderPluginParityTests`, `ProviderPluginRuntimeTests` and
`Sub2APIPluginGoldenTests` under `Tests/CodexBarTests` (each `.swift`). Their paths
remain in an explicitly historical gate set so modified/deleted/renamed old inputs
still select macOS and Linux. Every existing historical-trigger assertion and
aggregate/unknown-path gate remains; required job selection is unchanged.
At the patch01 checkpoint, patch02 was held for qualified compile-once integration;
patch01 alone leaves the old manual full-JSC workflow consumer obsolete. Neither
full-route qualification nor real packaged-app proof is claimed. Root retains
nightly and compile-once integration. No duplicated PR38 matched campaign was
started. Live publication preflight rechecked
PR39 at the expected head with no reviews/comments, PR26 unchanged at the cleared
head, the canonical repository ID, and absence of an existing product branch/PR.

Shared test fixtures use Codex/Claude and distinct account IDs where the subject
is currency, partial spend, persistence, isolation or refresh ownership. Removed
Mistral/Vertex/Cursor billing adapter and multiple-independent-provider routing
cases have no retained route; generic monetary truth, widget provenance, Claude
365-day history, Codex batch revalidation, publication coalescing, concurrency and
all scanner/persistence scale regressions remain. The Kiro-named shared TTY suites
remain; parser assertions are replaced only where the deleted Kiro parser was
not the cleanup contract. Two shared arithmetic/publication suites were renamed
away from the deleted Antigravity fixture producer. Codex dashboard fixture
`Fixtures/Providers/OpenAI/pro-normal.html` stays, as do CostUsage/PiFamily and
shared process fixtures. The two overview Claude nil-selection assertions still use
an empty synthetic token store; they do not depend on the removed Cursor dormancy
policy. Removed Kiro preference localization assertions leave the shared System
localization checks intact.

Initially published [draft PR41](https://github.com/Jones-Systems/CodexBar/pull/41), stacked on
PR39. Source removal commit: `39ebae79e3f0dd31e4afc9d2bb2f4dba5a4ac808`.
The first hosted lint job caught a stale parser hash before reaching the pending
CI-sibling contracts. Existing `Scripts/regenerate-codex-parser-hash.sh --write`
and `--check` produced and verified `56738678d8c0245c`; generated-only repair
commit `e0575c44592208fa16d0ac71d7b14044c0b49418` changes no generator semantics.
The final authorized Sol Max review completed against the source commit with that
explicit generated-only disposition. Seven findings were addressed in source commit
`43b9ae226e05f6850da3a0f5bb866135fe8a5a00`: actor isolation, two dangling CLI
declarations, one obsolete Cursor-helper test and three invalid fixture/oracle ports.
No further reviewers ran; native validation of the fixes remains pending.

The transferred cleanup and gate repair are committed as
`f1bae83de761ee383e5845111993671f1ed308cb`. Existing provider manifest regeneration
changed only one generated Swift doccomment; its line count and implementation
are unchanged. Final generator and path-gate checks pass, along with four profile,
17 launch and 18 relocation fixtures; package path/strip/stub-signing/plist/checksum
checks pass. Nine changed shell scripts pass syntax checks, all 179 local document
links and the llms index pass. These fixtures execute only owned synthetic children;
they prove no real app, signing identity or native macOS sandbox behavior. Required
local commands were reattempted after integration: `make check` exits 2 for absent
plutil and `make test` exits 2 for absent Swift. Every test start used fresh admission
below 85% CPU and the nonblocking benchmark lock; owned fixture scratch was removed
and absence verified. No install, live probe or extra review agent ran.

Hosted follow-up at `3e93ca222b70c5ce6c438375ba3ca5b7f3413ca2`,
[run 40123429893](https://github.com/Jones-Systems/CodexBar/actions/runs/40123429893):
both Linux architectures compile, then fail three CLI renderer tests with four
issues. The footer fixtures had stale Cursor/Grok expected names after their
inputs were ported to Claude; only expected provider names change. The original
credit-description integration selected Kilo, whose removed descriptor at the
base explicitly set `primaryDescriptionIsDetail: { _ in true }` (line 88).
Neither retained descriptor enables that policy. Remove only that deleted-feature
case from both native and Linux mirrors (36 lines each), preserving shared footer,
reset-style and terminal-width assertions. The width fixture now uses an equally
long Claude account title. No product formatter or source behavior changes.

The same run's actual lint failure is job 120959693184: the site checker required
a legacy universal-provider banner literal in README while site copy still
advertised 69. Root transferred `Scripts/check-site-locales.mjs` at 3:06:30 PM EDT
for a truthful count and explicit provider-ID inventory contract. All 23 localized
product descriptions, headings and hero titles now name Codex/Claude; 35 obsolete
provider/authoring cards and 28 social tiles are removed. README and visible site
and social inventories must exactly match UsageProvider IDs, including uniqueness;
all independent locale/token/key/asset checks remain. Historical restoration notes,
author attribution and original assets remain. The outdated social banner is no
longer embedded, and social metadata uses the existing 512-pixel app icon. No site
was published. Exact locale checking passes (23 locales, 138 message keys), plus
13 contained actual-checker fixture cases: valid product and historical notes;
missing/extra README IDs; missing/stale/unmarked/duplicate visible cards;
missing/stale social tiles; stale locale count, token drift and missing asset.
The cases prove rejection behavior without a duplicate regex implementation.
Repair commit `b0e2069e515ffecd72de920f0aca96547750ab55` passes the exact node
checker and both changed JavaScript syntax checks, all 178 current local document
links and the generated llms check. Required local commands were reattempted under
fresh admission and the shared lock: `make check` exits 2 for missing plutil;
`make test` exits 2 for missing Swift. Owned fixture/check scratch is removed after
process drain and absence is verified. No manual hosted rerun is dispatched.
This follow-up does not change product source/build-size metrics. It removes two
lexical test declarations; hosted native qualification remains pending.

Root reported completed run `40124736394` at exact
`41b9f8af54d3c989c74e7abb0e96d20d0ead251f`: Linux x64, Linux ARM64 and musl
all succeeded. This qualifies the renderer fixture repair on both Linux architectures;
the aggregate failed only known lint, and draft macOS skips remain unqualified.
The direct lint job `120963638168` log lists exactly 38 SwiftLint errors: five
obsolete suppression rules, 28 long lines and five multiline-argument violations.
Repair `ad4aea4f101ba50a48f38e285d683359f8e81672` removes only the named rules
(and the matching golden-test enable), wraps existing expressions and preserves
all assertion tokens, fixture literals, scanner/persistence limits and declarations.
No renderer behavior changed and no new rule was disabled. Removing source comments
shifts 11 existing catalog line anchors by one; all 312 entries, fingerprints,
counts, anchors, reasons and scanner bytes otherwise remain identical.

Bounded lexical inspection against `41b9f8a` passes for all 12 formatted/comment
files, including exact string-literal byte sequences and balanced code delimiters.
All 312 recorded catalog anchors match. These files have new Git blobs; token
preservation is not exact-blob or new-head compiler/SwiftLint qualification. The
60 cost-suite blobs and four critical history/identity/catch-up suites still match
the original base exactly, and no shared fixture changed. Existing parser-hash
`--check` passes unchanged. Fresh per-command CPU samples were below 85% and each
serial command acquired the nonblocking shared lock. Required `make check` and
`make test` were attempted: plutil and Swift respectively are absent (exit 2), so
no native formatter/test pass is claimed and no tools were installed. Initial
scratch-catalog, fixture-parent and index-command setup errors were corrected;
none ran native tests or prompted product/assertion changes. Details and the final
passing static results are in the comparison record. Owned scratch is removed
after process drain. Root retains the CI watch; no manual run or extra agent is
started. At that checkpoint, exact new-head qualification and the draft hold remained.

Root resumed this lane after qualifying exact PR40
`951c99a96b052e1a70898e75330554403bb643b3` in run `40148474449`: all nine
checks succeeded, including producer `121034849021` and shards `121037780364` /
`121037780442`. Root observed complete-fingerprint verification across runner
images and matching discovery SHA256
`67d0307bbff37082f0df4ff1e1a95181e8bacf43d886e13801fd28f72216a49b`.
This is prerequisite evidence for that exact source, not qualification of PR41.
Root's bounded transfer authorizes ordinary local merge, patch02 consumption,
normal publication and removal of the draft hold; no remote PR merge, install,
extra agent/reviewer or manual campaign is authorized.

Ordinary merge `5f4dc85a5cf8421bb5913ec544c218da56353531` has exact parents
`f134f56e8fee597de1822688eac6530cd01149ed` and qualified `951c99a`. Three
conflicts in AGENTS.md, Scripts/lint.sh and docs/testing-profiles.md preserve the
product removals and compile-once/normal-nightly contracts. The nightly behavior
is already in the qualified descendant; no separate merge of historical nightly
commit `0110a56430470106ad7ffed6c96707d3eb5cc636` is needed.

Frozen `02-after-compile-once.patch` SHA256
`1633958a3be59d768be2afc3722c71146c047a84db27cd043a69ada774af6d77` was
reverified against its retained manifest. Actual merged-tree apply checking found
two expected context collisions: Scripts/test_swift_test_artifact.py and
docs/ci-test-build-handoff.md. Five clean paths apply directly; the full-profile
method and handoff paragraph are adapted narrowly. All surrounding native fixture
bytes and four qualified artifact/native/aggregate implementation/test files stay
identical. The workflow input description now truthfully says both profiles select
retained Codex/Claude tests. Patch02 removes only the retired JSC worker route,
its engine wrapper and four wrapper-only tests. Full still proves exact profile
identity, skip-build discovery/execution and cleanup. Nightly remains 05:00
America/New_York with normal profile and separate concurrency; no schedule is
activated on this task branch. The sibling retains its frozen handoff until root
confirms consumption; this lane does not clean another worktree.

No product Swift, Swift test, Package.swift, dependency, resource or profile-manifest
blob changes during this integration. The spend/history scale, identity, quota,
account/auth, offline fallback and shared TTY protections remain intact. The first
check admission found the shared benchmark lock busy and started no test; ready
source/specification/evidence work continued without waiting on that lock.

Patch02 consumption commit `ab357f8d874326331e6a32c0abe0bc2ce310287b` changes
only its seven declared paths. Read-only source inspection passes for seven
Python AST files, three shell syntax files and workflow YAML using the existing
PyYAML BaseLoader. The parsed job inventory and normal nightly schedule are
preserved; retired JSC runtime entrypoints are absent. Git whitespace inspection
passes. Across three final admissions separated by ready source/evidence work,
the shared benchmark lock remained busy. No affected fixture, generator, profile
validation or make command started in this resumed slice, and no queued wait was
created. These checks are deferred, not passed. Swift/plutil/formatters remain
absent; the prior make attempts and portable passes remain tied to their recorded
older revisions. Coherent source is published for automatic CI with the draft hold
removed; root owns the exact-head watch and subsequent fixes. This transition does
not merge a remote PR, activate nightly scheduling or establish native/app-size
success. Owned check scratch is removed after evidence preservation; the frozen
sibling transfer remains intact.

Root's replacement qualification at `1d9787f8b4075068f3282cb723e42170a6e702c3`
failed SwiftFormat in [run 40151412652](https://github.com/Jones-Systems/CodexBar/actions/runs/40151412652),
producer `121044538055`, before compilation/native preflight. The saved log reports
210 rule diagnostics, 65 of 1346 files requiring formatting and 4 skipped.
Linux `lint-linux` invokes SwiftLint and portable/JavaScript checks, but no
SwiftFormat; the macOS producer's `lint-macos` invokes the pinned SwiftFormat
0.61.1. The saved log confirms that version. There is no evidence of version drift;
Linux lint success did not cover this gate.

Scoped repair `cbada66dac0fd4f844ec594c142f09c67d6e740b` changes only the 65
reported Swift paths: blank lines,
indentation, brace/property/collection wrapping and comment classification, plus
the explicitly reported redundant/hoist rules. No rule/configuration or check gate
changes. Source-only lexical inspection compares full raw/multiline/interpolated
literal tokens and code tokens against `1d9787f8`: 52 files retain every code token;
all function names and 467 edited-file `@Test` declarations remain. All literal
bytes match in 64 files; the only changed literal is the architecture catalog's
relative `codex@5` to `codex@4` offset after removing one blank. The 312 exact
anchors match current source, with 32 line-number updates; scanner code is unchanged.
No assertion, fixture value, numeric limit or provider-isolation branch is changed.

The non-whitespace review is explicit in the comparison: directly return an
unmutated descriptor array; remove one static qualification without shadowing;
use five single-expression implicit returns; delete three empty, nonconforming
extensions; remove unused throws/async effects from two tests whose bodies lack
the corresponding work; and hoist the sole throwing argument's try to its containing
expression without changing arguments, evaluation order or propagation. This is
bounded source evidence, not Swift AST/compiler or native test evidence.

82 paired indent/trailing-space diagnostics refer to already-empty lines inside
CLI help and the RPC test's embedded script. Their raw literal bytes are preserved.
The diagnostics alone do not establish whether these paired reports persist after
surrounding normalization; the next actual pinned formatter run must decide. No
local formatter pass is claimed. Existing unrelated legacy-provider comment wording
near the single-expression returns is outside this formatting-only repair.

Fresh admission permitted one serial process for each command, and the shared
nonblocking lock was acquired. Parser hash and provider generator `--check`, normal
and full profile validation, and Git whitespace checks pass. Required `make check`
and `make test` were attempted and stop at missing plutil and Swift respectively
(exit 2); no installer, compiler or native executable ran. The test runner removed
its owned fixture parent and verified absence. No tools were installed. The
comparison stores the fresh CPU/RAM samples, exact blobs and semantic dispositions.
Sixty cost suites, four critical history suites and seven shared process source
files retain their existing exact-base proof; fixture files are untouched. Reported
TTY test files have whitespace changes, so old whole-file blob identity is not
claimed for those tests. All harness/workflow/native-fingerprint files, scheduling
and frozen consumption records are unchanged in this repair. Root owns the next
normal automatic exact-head CI gate; no extra watcher, manual run, agent, review,
remote merge or host effect is started. App-size/cold-build evidence remains absent.

Root's next saved [run 40153295699](https://github.com/Jones-Systems/CodexBar/actions/runs/40153295699)
at `88d766182` reports only three residual diagnostics in two files, still before
compilation/native preflight. No CLIHelp/RPC literal diagnostics remain; their raw
bytes stay intact. Repair `38d63baa0375809b36f79bd7770a301a78128768` inserts lowercase `self.` on the
existing static cost-forwarding call and outdents two catalog reason values by
four spaces. This matches unchanged `--self insert`, the same-file static
forwarding context and the pinned [redundantSelf rule](https://raw.githubusercontent.com/nicklockwood/SwiftFormat/0.61.1/Sources/Rules/RedundantSelf.swift);
uppercase `Self.` belongs to a separate rule. The enum metatype, method/arguments,
closure, await, all literals and tests are unchanged. Exact source substitution
and all 312 catalog-anchor checks pass; catalog metadata/scanner bytes remain.
Fresh serial admission and the nonblocking lock allowed the affected checks.
`make check`/`make test` again stop at missing plutil/Swift (exit 2), before any
installer/compiler/native executable. No native formatter pass is claimed.
Only these three source lines and existing evidence change; source/test file,
line and declaration counts, all harness/native/schedule/frozen-consumption bytes
remain unchanged. Product/test byte counts change by +5/-8 from qualification
and indentation only. Root retains normal automatic exact-head CI watching.

At PR head `504398c14944516191d9b162135f504634f3deb9`, root's saved
[run 40153719090](https://github.com/Jones-Systems/CodexBar/actions/runs/40153719090),
producer `121050508845`, passes SwiftFormat (0/1346 files, 4 skipped) and complete
native-tool preflight with `build_allowed=true`. Its tested PR merge checkout is
`2cf0e8d9341f19223ce3173ad84fba6eed92dda1`. Compilation then reports two distinct missing
members, repeated across compilation: obsolete Alibaba startup initialization and
the shared enabled-provider-instance predicate. Shards skip because the producer
fails; root reports no separate aggregate defect. This is failing-before compiler
evidence, not successful product compilation.

Repair `ffaebabdba0c0394bc0ebd6fa3a42e53c008763d` removes only the orphaned Alibaba initialization call.
At base `91bd5fb4`, that deleted helper in
`Providers/Alibaba/AlibabaCodingPlanSettingsStore.swift:58` only auto-enabled
Alibaba from its token and wrote its migration marker. The shared instance
predicate lived inside deleted `UsageStore+UserPlugins.swift:7`; its original
Codex/Claude branch called `isProviderAvailable(provider, now: now)`. Restore that
branch in `UsageStore+Accessors.swift`, with an explicit false result for unknown
IDs before any availability/credential lookup. Keep the enabled-list filter and
the complete existing availability/environment/token-account/cache policy unchanged.
A bounded sweep of all nine methods from these two deleted files finds no other
remaining caller; only the restored predicate and existing call remain.

One added parameterized regression covers both retained providers: independently
available providers remain in background work, both stay listed for display,
unknown IDs never consult another provider, and disabling the available provider
excludes it. It uses dictionary-backed defaults, explicit in-memory stores and
contained config/account paths, disabled keychain policy/detection, testing startup,
a unique owned fixture root, watcher shutdown and failure-reporting cleanup. All
pre-existing test source in the coverage suite is byte-identical around this
addition. No test is removed, skipped or weakened. Its execution awaits native CI.
Two catalog line pins move by five; all 312 anchors match, and all other metadata
and scanner bytes remain unchanged. Parser/provider generation checks and both
profile contracts pass. Fresh telemetry/nonblocking serial lock checks pass source
inspection; required make commands stop at missing plutil/Swift (exit 2) before
installer/compiler/native tests. No local native pass or installed tools are claimed.
All harness/native/fingerprint/schedule/frozen-consumption bytes and retained
cost/history/process/fixture proofs remain intact. Root retains automatic exact-head
CI watching; no manual run, extra agent/review, remote merge or host effect occurs.

Exact committed-blob [comparison](https://github.com/Jones-Systems/CodexBar/blob/dfb3b702f88597f766b79f4fee9c1755f2c5d1ce/docs/engineering-specs/slim-codex-claude-comparison.json)
at source revision `6e511c38eb263d590700ceeccf93ae0d5894bf7a`:

| Inventory | Base | Product candidate |
| --- | ---: | ---: |
| Product Swift files / lines | 1,201 / 307,271 | 651 / 193,218 |
| Product C/header files / lines | 21 / 79,719 | 1 / 1 |
| Test Swift files / lines | 1,059 / 368,064 | 733 / 252,269 |
| Lexical Swift Testing declarations | 10,616 | 6,569 |

331 test paths were removed and 5 added, including shared-suite renames; these are
not runtime case counts. Package targets `CQuickJS` and `CodexBarPluginTests`, core
JavaScript resources and JavaScriptCore linkage are gone; no external package was
removed. Provider enum cases go from 69 to 2. Git-blob checks preserve 56 cost
regression suites, 7 shared process files, 4 critical history/identity/catch-up
suites and 19 shared fixtures exactly. Four more cost suites retain all 29 methods,
with five adapted methods and 24 byte-identical method bodies; assertions, fixture
literal bytes and numeric tokens are unchanged. In the remaining cost suite, only the
Cursor remote-adapter day-boundary helper test was removed; all other 12 shared
day/currency tests are byte-identical. No scanner limit or persistence-scale proof changed. The lexical removal sweep covers 1,144
retired top-level declaration names with zero remaining product/test references.
Architecture scanner code is unchanged; 312 catalog entries match 651 shipped
Swift files with zero source-inspection findings. None of these replace compilation.

Comparable executable/bundle sizes and cold-build times are unavailable. Following
source/harness closure and removal of the draft hold, root's next gate is exact-head
automatic macOS/Linux qualification, then exact comparable hosted macOS builds
with matching toolchain, architecture, configuration and dependency/cache conditions.
Source counts are not build-time or binary-size estimates. Prerequisite PR40 success,
old PR41 Linux/musl successes and draft macOS skips do not qualify the new head.

Test-module closure repair starts from verified clean sole-owned head
`7215b63bec5f50e4612da7bda647b4e0b90b0349` and matching open, non-draft PR41.
Root's saved run `40154587231`, producer `121053186896`, passes SwiftFormat
(0/1346 files, four exclusions) and native preflight, then reports 46 unique test
compiler diagnostics across 17 paths. These diagnostics include inference cascades;
no test execution result is established. Root retains hosted watching.

Bounded plan: preserve all Claude metadata/classifier/parser/scanner methods and
fixtures by selecting the retained scanner's explicit Vertex inclusion/exclusion
filter under the Claude cache identity. Four previously exact cost-suite files
will change; refresh the exact-blob proof and preserve method-level assertions,
fixture bytes, limits and the unchanged remainder. Keep the forecast history
fixture pure/nonisolated, the shared Codex/Claude cookie/manual-source and widget
config-churn assertions, native-profile/fleet dispatch, and generic cost styling.
Build localized SPEND screenshots from synthetic retained providers with distinct
IDs. Remove only six individually identified feature-only methods: Copilot fallback
source switching, the plugin pane's Catalan label, the OpenCodeGo estimate capture,
two hook status transport methods, and MiniMax API-region persistence. No retained
quota/auth/TTY/fallback/accounting behavior or scale limit is reduced. The 17 paths
in the saved diagnostic list and this existing spec/note/comparison are the write
cone; no product, harness, native artifact, schedule or signing changes are planned.
Scratch is owned at `.build/slim-product-work/test-compile-7215` and is removed
after durable evidence/publication. No tools, agents or manual campaigns are started.

Test compilation repair `7a8a3717827e6302defd1175269a72ec07499bf7` addresses all
17 reported paths in one source batch. Augment callback arguments and retired
ClawRouter style input are removed without changing retained dispatch or generic
cost assertions. The shared manual-cookie fixture now uses dictionary-backed
defaults and retains both Codex/Claude expectations; widget config-churn uses the
disabled Claude API-key setting. The forecast history wrapper loses only its
incorrect MainActor annotation: its body and all suite test bodies stay exact.
Localized SPEND uses a synthetic Codex report plus unavailable Claude roster;
range captures use distinct Claude/Codex inputs with explicit two-ID assertions.
Original screenshot rendering, accessibility and range assertions remain.

Exactly six feature-only methods are removed:

| Method | Removed feature and retained boundary |
| --- | --- |
| CodexSessionQuotaFalseRestore: source change establishes a new reducer baseline | Its second source was Copilot fallback; primary is now the only representable source. Owner/reset/false-restore methods stay exact. |
| LocalizationLanguageCatalog: Catalan plugin sidebar terminology | Plugin pane/sidebar removed; shared locale/key/token catalog remains. |
| PaceVisibilityScreenshotRender: renderOpenCodeGoEstimateScreenshots | Only OpenCodeGo estimate capture; Claude pace on/off capture and input/PNG helpers remain exact. |
| RefreshFailureHookStatus: maps URL errors to coarse categories | Hook-only dispatch API removed; no surviving source consumer. |
| RefreshFailureHookStatus: never forwards the raw error description | Hook-only status transport removed; shared credential/header LogRedactor privacy tests remain exact. |
| SettingsStore: persists MiniMax API region across instances | Only the deleted MiniMax preference; shared config persistence/reload methods remain. |

The hook-status file is the only whole-file removal. No shared suite is removed,
no skip/disable is added, and no assertion or scale limit is relaxed. Source
inspection confirms the original Vertex provider dispatch merely selected the
Claude loader with a Vertex filter. Four cost files now select that filter
explicitly with Claude cache identity. All 29 methods survive; the five adapted
methods keep exact assertion-token sequences, fixture string-literal bytes and
numeric-token sequences, and the other 24 method bodies are byte-identical.
Two scanner method names now describe inclusion/exclusion; both scalar Bool
parameter cases and frozen classifier cases remain. The same-cache exclusion
check retains filter-change reparse coverage. The previous 60-exact-blob statement
applies through `7215b63`; current proof is 56 exact cost files plus four adapted,
with per-method before/after hashes in the comparison. The separately recorded
Cursor helper removal still preserves its other 12 shared tests exactly.

Independent Git-blob recount corrects earlier declaration totals: base 10,616
(previously reported 10,575), prior `7215b63` 6,574 (previously 6,545), current
6,569. A lexical token count and independent line-pattern count agree in every
base/prior/current test file. The old extraction cause is not established; this
correction is not new or executed coverage. This batch removes five Swift Testing
methods and one XCTest capture method. File/line/byte totals independently match
the old source inventory before the batch; current tests are 733 files / 252,268
lines / 10.43 MiB. Product source remains exactly 651 Swift files /
193,218 lines. There are no product, scanner, harness, artifact/fingerprint,
schedule, signing, fixture or high-limit persistence changes.

Fresh admission and nonblocking serial lock checks pass both profile contracts,
four profile regression tests, parser/provider generation, 181 documentation links,
llms index and whitespace. Static proof finds 16 retained edited Swift files with
balanced lexical delimiters, zero retired code tokens across all 733 test files,
243 other touched-suite method bodies unchanged, and no new overlong changed line.
Initial owned count-helper setup lacked __file__; corrected before a successful
source-only recount. One later lock-busy start ran nothing; ready evidence/Git
work continued before a fresh admitted successful check. Required make commands
again stop at missing plutil/Swift (exit 2), before installer/formatter/compiler or
native test execution; the runner's fixture parent was removed with absence
verified. No tools were installed. Local native compilation/formatting and new-head
runtime results remain unavailable. Prior formatter/preflight success does not
qualify this repair. Root's next gate remains normal automatic exact-head producer,
both execution shards and applicable Linux/aggregate checks; no child watcher,
manual campaign, agent/review round, merge, installation or host action is started.


Narrow macro repair begins at verified clean sole-owned head
`898e776bd385132f52fd472569ffa1e1ac988f26`, with matching open non-draft PR41
and unchanged PR39 base. Root's run `40157119793`, producer `121060801893`,
passes SwiftFormat (0/1345 files, four skips) and complete native preflight,
then reports one distinct test compiler error repeated 48 times. At gatekeeper
lines 155–157, Swift Testing expands a nonoptional compactMap result using an
optional `.isEmpty` getter. Plan: evaluate the exact descriptor/credential/tuple
expression into a named local before #expect; preserve the empty expectation,
all neighboring assertions, test identity and every scanner/catalog byte.
Check adjacent assertions for the same shape. Only that test and existing
spec/note/comparison are owned for this repair. Product/accounting/harness/native/
fingerprint/schedule/frozen-consumption bytes stay unchanged. Scratch is owned
at `.build/slim-product-work/macro-898e` and removed after durable publication.
Root retains automatic CI watching; no manual run, agent/review or host effect.


Macro repair `6e511c38eb263d590700ceeccf93ae0d5894bf7a` changes only the gatekeeper expression: the exact
`descriptors.compactMap` closure, optional credential-label filter and
`(descriptor.id, $0)` tuple now evaluate into `apiKeyDebugLabels` before
`#expect(apiKeyDebugLabels.isEmpty)`. compactMap returns the nonoptional tuple
array identified in the diagnostic. The macro no longer receives the nested
optional chain inside its property-access expression; the original empty-list
expectation and evaluation are preserved. No descriptor, test, assertion or
neighboring contract is removed or weakened.

Static readback proves the entire file except that extraction byte-identical:
39 test declarations and 77 #expect calls remain. All seven other assertions in
the affected method are exact. Adjacent ordered closures and capability checks
have no other nested optional-chain/closure/direct-isEmpty shape. Scanner and
catalog suffix bytes are unchanged; all 312 line anchors still refer to unchanged
shipped source, so no reanchor is needed. Accounting (56 exact cost files, four
adapted files/all 29 methods), other tests, scale/fixture, product, artifact/native,
harness, schedule and frozen-consumption bytes are unchanged from `898e776`.
Inventory changes only by one test line and 50 bytes: 733 test Swift files /
252,269 lines; 6,569 Swift Testing declarations. Product counts are unchanged.

Fresh per-command CPU admission and successful nonblocking serial lock checks pass
source preservation, both profile contracts, parser/provider generation, 181
documentation links, llms index and whitespace. Required `make check` and
`make test` again stop with absent plutil/Swift (exit 2), before any installer,
formatter/compiler or native test; the fixture parent was removed and absence
verified. No tools were installed. Native macro expansion and repaired-head
compilation/execution remain unavailable locally and pending automatic CI.
Root's exact prior-head formatter/preflight success is recorded, with the single
macro error and 48 repetitions; the aggregate only reflects producer failure and
skipped shards. No child watcher, manual campaign, new agent/review, merge or host
action is started. Owned scratch is removed after publication/readback.

Runtime fixture repair begins from verified clean sole-owned
`232c5520b3c30680667dbf9979ff416f28b3ad8f`, matching open non-draft PR41 and
unchanged PR39 base. Root's run `40158541514` compiles successfully; both workers
restore/skip-build with verified complete fingerprints across the newer producer
and older worker images. Both discover 6674 IDs. They stop after first failed
groups (36 and 73 successful groups respectively, each of 85 selected groups),
so neither full qualification nor savings is established.

Diagnosis before edits: the former Perplexity cookie fixture was converted into
an existing unscoped Codex key and overwrote its expected global value. Keep the
Claude/default/account versus Codex/default/account isolation and all payload/count
assertions; place the former third-provider payload under a distinct synthetic
Codex profile scope. The standalone menu fixture converted Cursor to Claude;
unchanged production Plan Usage grouping now applies. Use the real retained
initial-quota-refresh state with cached cost but no usage snapshot, when existing
policy hides Plan Usage, and assert that standalone precondition. Preserve the
exact separator/nonadjacency assertions and production grouping. Touched menu
settings use dictionary-backed defaults and memory stores.

Bounded related inspection covers these three editable tests (including
CLICookieRefreshTests' duplicate Claude presence check) plus read-only cookie
conditional-mutation, Keychain cache, provider identity, animation signature,
icon observation and StatusMenu fixtures. Restore the duplicate explicit presence
check to distinct Codex/Claude IDs. No other demonstrated identity collapse was
found in those scoped fixture regions. No removal, skip, looser assertion,
accounting/scale or product-source change is planned. The write cone is exactly
those three tests plus the existing spec/note/comparison. Scratch is owned under
`.build/slim-product-work/runtime-232c`; root retains CI watching, with no child
watcher, campaign, new agent/review, merge, installation or host effect.

Runtime fixture implementation is limited to three test files. Exact-edit
comparison against the captured `232c5520` blobs preserves all 52 test
identities and 182 existing assertions; one standalone-menu precondition is
added. The global/account/profile cookie entries now occupy five distinct keys
across Codex and Claude, with every original payload and clear-count expectation
retained. The original separator and grouped-history expectations remain intact.
The six audit-only paths, all product source, other tests, architecture catalog,
native artifact/fingerprint harness, schedule and frozen-consumption proofs are
unchanged. The cache implementation and both production menu grouping files are
also byte-identical to the PR39 base. No test is removed or skipped.

Fresh admission before each local command allowed one serial process under the
nonblocking benchmark lock: CPU 16.93–50.62%, available RAM 39.27–43.67 GiB;
one fully used core is 6.25% of host capacity. Exact fixture preservation,
normal/full profile validation, both existing generator `--check` commands,
181 documentation links, the llms index and whitespace checks pass. The initial
scratch inspector assumed a repeated fixture suffix was unique; constraining
that inspection to the named standalone method corrected the inspector without
changing test bytes. `make check` exits 2 at missing plutil before installing
lint tools; `make test` exits 2 at missing Swift and verifies removal of its own
fixture root. Native formatter/compiler/runtime checks remain unavailable
locally. The source-only proof does not qualify either runtime repair; root's
normal automatic exact-head CI is the next gate. App-size/cold-build comparison
remains unavailable, and partial execution does not establish savings.

Source repair commit `d5b0ee5a1a7b4ab9f76cfad07bfeebd20161711a` contains the three fixture edits and
specification/diagnosis. The comparison records exact before/after hashes,
35/5/12 unchanged test declarations, assertion counts and the bounded audit.
Product inventory stays 651 Swift files / 193218 lines; test inventory stays 733
files / 6569 declarations, now 252281 lines and 10935320 bytes (+12 lines/+658
bytes). These declarations differ from hosted discovery's 6674 runtime IDs.
All 56 exact cost files, four adapted cost files/29 retained methods and the
separate day-selection suite's 12 shared methods retain their prior proofs.
The final evidence-only commit changes the existing note/comparison, and the
coherent publication contains no further source, harness or fixture mutation.

Menu runtime closure starts from verified clean sole-owned PR41 head
`488adcad444ccc342e090de9734a1ae327fe8781`, still on PR39 base `91bd5fb4`.
Root run `40160928065` passes formatter/lint, all three Linux jobs and the
producer. Both workers verify complete native fingerprints and execute, then
stop at later groups: 51/85 and 74/85 successful, no timeouts. Earlier cookie
and spacing failures progress, without establishing complete-suite success.

Before edits, source/base comparison identifies removed balance token/metric
inventory and a Cursor tertiary-lane fixture incorrectly mapped to two-lane
Codex. Keep retained placeholders, editor controls, lanes and all methods.
Overview details originally belonged to Zai without generic history; retained
Codex legitimately has Plan Usage. Replace that obsolete no-submenu assumption
with the exact generic history chart contract while retaining declarative rows.
The two deferred selection fixtures need supported first-refresh Claude rows
without history submenus, so their existing menu-item action is provider
selection rather than the native submenu no-op. Preserve selection, rebuild,
next-open, card and tag assertions. The rendered-action fixture shares that
condition and must assert the actual selection selector.

The merged refresh case formerly required Claude plus Gemini while disabling
Codex. Preserve automatic clearing when Codex is disabled, re-enable it without
reselecting it, and order Claude first for a real two-provider merged refresh;
keep all Codex-dashboard isolation assertions. The overview subset now has one
of two providers; assert its exact row identity. Explicit empty selection must
use both real UI deselection operations so the active-provider edit signature
is recorded; raw empty storage alone intentionally defaults below the limit.
No product behavior change or test removal is planned.

Write scope: MenuBarLayoutRendererTests.swift, MenuBarLayoutTests.swift,
StatusMenuOverviewSubmenuTests.swift and StatusMenuTests.swift, plus the existing
spec/note/comparison. Bounded read-only audit covers all other changed
StatusMenu/MenuBarLayout test files and shared menu fixture/capability/action
source for duplicate IDs, stale indices/tags, raw-empty selection and submenu
activation. Exact path inventory and captured before blobs live under owned
`.build/slim-product-work/menu-488a`, removed after publication. Accounting,
auth/TTY/fallback/limits, source/harness/fingerprints/schedule/frozen consumption
remain unchanged; root alone watches CI, no new agents/reviews/manual runs.

Bounded audit also found two raw-empty overview setups in
StatusMenuViewportRestoreTests.swift (the ABA and queued-refresh methods).
Extend test write ownership to those two fixture setups only: use explicit UI
deselection with the same two providers and assert resolved-empty state. Keep
all interaction-generation, stale-restore, queued-task assertions and budgets.
Other 24 audit-only paths remain read-only. Both retained descriptors exclude
`.tertiary` as a direct menu metric, unchanged from the base; retain the synthetic
tertiary snapshot and explicitly verify it cannot advertise an unsupported
lane for either provider. Semantic/scoped Claude quota fields stay covered.

The menu closure changes five test files with all 168 test declarations
retained. Six assertions receive specific obsolete-feature or stronger-contract
dispositions (20 retained placeholders, 17 retained metrics, two supported
lanes despite tertiary data, exact generic Plan Usage chart, exact Codex subset
row and the actual selection selector); all other existing assertions are
byte-identical. Eleven assertions are added, bringing 629 to 640. One declarative
details test is renamed to state the retained generic-history behavior. No test
is removed/skipped, and no tolerance, wait, retry or numeric navigation/viewport
budget is changed. All deferred selection and viewport assertions remain exact.
The remaining 24 bounded audit paths are byte-identical. Provider-array,
raw-empty, high tag/index and row-action inspection found only the repaired
patterns above; this is source inspection, not full runtime coverage.

Source proof confirms the direct-lane resolver and both retained descriptor
metric blocks are byte-identical to PR39, as are provider navigation and the
retained generic overview-submenu/selection suffix. The submenu file's earlier
prologue removed OpenAI API/Mistral branches, so the scratch inspector was
corrected to compare the retained suffix instead of assuming the entire file
was unchanged; its indentation delimiter was then corrected. No product or test
bytes changed between those inspector retries. All product source, other tests,
architecture anchors, accounting limits, native harness and schedule remain
unchanged from `488adcad`.

Fresh admission (CPU 14.15–46.95%, RAM 40.61–44.36 GiB; one core is 6.25% of host
capacity) and the nonblocking benchmark lock allow one serial check at a time.
Menu/method/assertion preservation, normal/full profile validation, parser and
provider generator `--check`, 181 documentation links, llms index and whitespace
checks pass. `make check` and `make test` exit 2 at missing plutil/Swift before
native lint/compile/tests; no installation occurs, and the runner removes its
exact fixture parent. Root's normal automatic exact-head CI is the next gate.
There is no new-head runtime pass or comparable app-size/cold-build evidence.

Menu source repair commit `f7a457bea54d630e51b527c8b061097c8a4f3e02` contains the five bounded test
files and spec/note. Exact before/after file/method hashes and six assertion
dispositions are recorded in the comparison. Source inventory remains 651 Swift
files / 193218 lines; tests remain 733 files / 6569 declarations, now 252324 lines
and 10937882 bytes (+43 lines/+2562 bytes). A single test rename changes its
identity without removing a declaration. All 56 exact cost files, four adapted
files/29 retained methods and the separate 12 shared day-selection methods keep
their prior proofs. The final publication adds only comparison/note evidence.

Dispatch/history closure starts from verified clean PR41 head
`5cee87b16c08bb0f31b4a912a8aee04161218fce`, with unchanged PR39 base `91bd5fb4`.
Root run `40163389886` has a successful producer and complete-fingerprint workers,
no timeouts, then stops after 59/85 and 74/85 successful groups. Saved logs show
two history issues and nine remaining navigation issues; no full qualification.

Source-bound trace before edits: the plain `overviewRow-claude` has controller
as target, `selectOverviewProvider:` action (both prior preconditions passed),
default tag 0, enabled because of its click closure, no submenu during the first
quota refresh, and its owning menu. `NSObject.perform` sends that selector;
receiver guards validate the represented prefix/provider and sender menu. It
then calls `activateOverviewRow`, which always finds a Claude fleet source,
even with no account rows, toggles summary expansion and invalidates the menu.
It intentionally does not enter provider-selection mutation. Fleet source and
activation match the base; the retained receiver/selection suffix also matches
(the file prologue previously removed OpenAI API/Mistral branches). Existing
OverviewFleetAccountsTests explicitly protects both providers expanding without
navigation. The original tests used Cursor, whose nil fleet source entered the
now-unrepresentable non-fleet row-navigation branch. The preceding repair fixed
submenu admission but stopped its trace too early; it did not resolve this fleet
branch and must be superseded without changing intended account interaction.

Move the two shared deferred/close navigation proofs to the actual provider
switcher NSButton action. Assert provider order, button target/enabled state and
NSApplication delivery; retain all original behavioral postconditions, tags and
wait budgets. Add one focused plain-row dispatch test for metadata, delivery and
accordion state without navigation; this covers real action delivery beyond the
existing direct-handler fleet tests. No product policy or source change.

History provenance is Zed to Codex (not Claude): Codex has a known-window whitelist,
where unknown-only metadata yields an empty set; the retained generic resolver
returns nil when unknown extras supply no known weekly window. Both policies
match the base. Exercise the generic resolver directly with the unchanged
unknown fixture, then prove saved Codex weekly history survives no current
snapshot and agrees with a valid Codex weekly snapshot containing that extra.
Keep the original visible/selected series assertions and verify saved usage.
Do not change Codex/Claude filtering, restore a retired provider or accept empty
history as success.

Exact write scope is StatusMenuOverviewSubmenuTests.swift and
PlanUtilizationHistoryChartMenuViewTests.swift plus the existing spec/note/comparison.
Read-only audit covers fleet, switcher-click and tracking test files and the
bounded dispatch/history source chain. Captured before blobs and source-trace
proof are owned under `.build/slim-product-work/dispatch-5cee`, removed after
publication. Accounting/auth/TTY/fallback/limits and native/harness/schedule/frozen
consumption remain; no agents/reviews/manual runs/installation/merge/child watch.

Dispatch source proof pins ten retained blocks to the base: fleet lookup and
activation, receiver/typed selection, switcher handler/applySelection/onSelect,
rebuild scheduling, Codex series resolver, generic resolver and chart whitelist.
All block hashes match. Prior logs did not record `NSObject.perform` delivery;
no local runtime delivery is inferred. The admitted row handler cannot navigate
for either retained provider. New assertions now distinguish actual dispatch
from this intended expansion branch and verify the real switcher callback.

The two edited files retain all six existing test declarations, rename three
for their valid retained scope, and add one focused plain-row native dispatch
case. Assertions go from 29 to 48. Original navigation state/card/tag/rebuild
postconditions and yield/sleep budgets are exact; row-only preconditions move
to the dedicated row proof while switcher target/order/enabled/delivery replace
them in navigation cases. The unknown-window fixture and original weekly/selected
history assertions remain byte-identical. The retained generic nil-whitelist,
Codex offline saved usage (42), and valid-weekly model equality add direct proof;
no expected history is replaced by empty/nil. All other tests and product source,
including existing fleet tests and accounting scale/persistence, remain exact.

Fresh per-command admission and the nonblocking benchmark lock allow one serial
process: CPU 14.46–46.25%, RAM 42.37–43.99 GiB; one core is 6.25% of host capacity.
Source trace/preservation, normal/full manifests, both generator `--check`
commands, 181 documentation links, llms index and whitespace checks pass.
`make check`/`make test` exit 2 at missing plutil/Swift before native lint/build/test;
no tools are installed, and test fixture scratch absence is verified. The repair
is still unqualified by native execution; root's automatic exact-head CI is the
next gate. App-size/cold-build comparison remains unavailable, with no savings
inferred from partial workers or source counts.

Dispatch/history source commit `4f0599a09c225f4a3486456b58f446afd6eb6a91` contains the two test files
and spec/note. The comparison pins ten source-block hashes, the old/new dispatch
trace, three test renames, one added delivery case and per-method preservation.
Product inventory remains 651 Swift files / 193218 lines. Test inventory remains
733 files, now 252380 lines / 10940792 bytes and 6570 declarations (+56 lines,
2910 bytes, one declaration). No runtime-ID total is predicted from declarations.
All 56 exact cost files, four adapted files/29 methods, four critical history
suites and 12 shared day-selection methods keep their prior proofs. The final
publication adds only comparison/note evidence; native qualification is pending.

Late settings/usage runtime closure begins at clean, bound PR41 head
`a1f5b3588cfb45148f54623a9b14ba665c2bd508`, base `91bd5fb4`. Root run
`40166212553` has a successful producer and verified complete-fingerprint workers;
they stop after 66/85 and 78/85 successful groups with no timeouts. Saved issue
lines show one explicit-empty settings issue and two highest-usage issues. Prior
dispatch/history groups progressed; this is partial execution, not qualification
or a savings measurement.

Before editing, traced the retained settings block from raw defaults through
normalization, active-set edit signature, resolution and preference clearing.
It is byte-identical to the base. The original empty fixture had seven active
providers (above the six-provider limit); the two-provider port needs actual
selection edits to record its active-set signature. Preserve the empty result
assertion and construct genuine user deselection through the public setter.
The ranking fixture ported Factory's secondary-first automatic presentation to
Claude, whose automatic presentation uses the primary lane. Explicitly select
Claude's supported combined metric to preserve the intended 70% ranking and
later fully-exhausted exclusion without changing product defaults or assertions.

Exact write scope: SettingsStoreTests.swift and UsageStoreCoverageTests.swift,
plus this note, the existing spec and comparison. Related selection/ranking test
callers are read-only audit scope; any additional required write will be named
before mutation. Scratch `.build/slim-product-work/settings-usage-a1f5` owns the
before blobs, scoped caller inventory and check evidence, and is removed after
publication and owned-process drain. No production, native/harness, schedule,
frozen-consumption, accounting/auth/TTY/fallback or limit changes; root retains
CI watching. No new agents, reviews, manual campaigns, installations or merge.

The bounded audit covers 13 changed selection/ranking caller files; 11 remain
byte-identical. The sole raw empty assignment was the failing settings case.
Other raw assignments intentionally test decoding/persistence, provider order
with the whole active set, or stale unstamped preferences; the SPEND fixture
selects both active providers. Existing empty/subset menu fixtures already use
public edits. Other ranking fixtures use primary-lane inputs or explicitly
combined metrics, with distinct Codex/Claude identities. No further writes are
needed and no shared helper changes.

The two repaired files keep all 85 test declarations and all 267 original
assertions byte-for-byte; four setup assertions make 271. They verify stored
empty selection, distinct display/background-enabled instances and the supported
Claude combined metric. All ranking snapshots/numeric values, Claude 70% winner,
subsequent Claude-100%-excluded/Codex-50% result, combined/single icon and stale
assertions stay exact. The later Claude snapshot replacement is intentional
and occurs after the first ranking, with no earlier identity collision.

Eight retained source blocks match the base: the complete selection preference
block, metric getter/setter, automatic and combined window resolution, maximum
lane helper, Claude spend-only override and enabled-candidate ranking. Initial
two scratch audit ranges also included the already-deleted average helper/case;
their failed byte-comparison is retained and corrected to the actual retained
boundaries. No source behavior or test assertion was changed to satisfy the
auditor. Final scoped preservation, 181 documentation links and whitespace pass.
`make check` passes the normal-profile contract, then exits 2 at missing plutil;
`make test` exits 2 at missing Swift before building/discovery/execution. Its
owned `.test-fixtures-pkq9_t1q` parent is removed and absence verified. No native
formatter/compiler/runtime success is claimed; root's automatic exact-head CI
remains the next gate, with full-suite qualification/timing still pending.

Source commit `e4e5d1699195fe5dcc832d1f5d0cf5259e2250e3` contains the two fixture repairs
and spec/note. Complete committed Git inventory confirms unchanged product
651 Swift files / 193218 lines / 7944079 bytes, and tests 733 files / 252392
lines / 10941438 bytes. This batch adds 12 test lines / 646 bytes, no test
declarations (6570 across 691 files with attributes), removals, skips or limits.
The first eight admitted checks use CPU 10.13–27.07% and 44.81–45.95 GiB available
RAM, with one serial process and the nonblocking benchmark lock; one fully used
core is 6.25% of host capacity. Final evidence readback is separately recorded.
All prior cost/history/TTY/privacy preservation proofs, 312 catalog anchors,
generator/source blobs and native/harness/schedule/frozen handoff bytes remain
unchanged. Only comparison/note evidence follows; app-size/cold-build evidence
is still unavailable and no partial-run or source-count savings is inferred.

Final evidence coherence/whitespace and documentation-link readback pass under
fresh serial admission (CPU 11.91% and 21.25%, 45.36 and 45.37 GiB available RAM).
Receipts are retained in the comparison; no subsequent test/source changes.

SPEND identity closure starts from clean, bound PR41 head
`761c9ee1f9b12d1b551e138e04c9d2026dd4389b`, base `91bd5fb4`. Root run
`40168464172` passes lint, all three Linux jobs and the producer. Shard 0 verifies
native compatibility, completes 68/85 groups, then traps on duplicate `codex`
dictionary keys in the first load of `refresh retains only sources that actually
failed`. This is a crash without retries/timeouts, not a savings result. The
other shard is still running at intake. Publication is held until root supplies
completed other-shard fan-in; no child watch/poll/manual run.

The concrete source path is loader result inputs -> `apply` ->
`Dictionary(uniqueKeysWithValues: nextInputs.map { (input.id, scope) })`.
The original fixture used distinct Codex/Claude/OpenAI source IDs; remapping
OpenAI to bare Codex duplicates the default input's ID before retention logic.
The ownership-change fixture repeats this collision and collapses its expected
two-source set. Preserve all refreshed/failed/absent and changed/stable ownership
roles through a distinct scoped Codex account ID, with only Codex/Claude provider
IDs and stable matching account ownership. Keep strict production dictionary
construction. The related auth-rotation fixture also mapped its unrelated OpenAI
provider to Codex; use Claude to restore independent-provider retention proof.

Exact initial write scope is SpendDashboardControllerTests.swift plus this note,
the existing spec and comparison; related SpendDashboard test files are read-only
identity-audit scope. Preserve methods, failure/invalidation assertions, money,
numeric fixtures, waits, cancellation and scale. Any added fan-in write scope is
named before mutation. Own scratch `.build/slim-product-work/spend-identity-761c`
is removed after evidence publication and command drain; preserve frozen handoff
and all production/native/harness/schedule/accounting/auth/TTY/fallback contracts.
No new agents, reviews, installations, merges or host effects.

Root completed fan-in releases the publication hold after both causes are
repaired: shard 1 verifies native complete fingerprints across producer image
`20261021.0445.8` and worker `20261013.0424.1`, then stops after 80/85 groups on
the generic weekly/session persistence fixture. Aggregate `121098755685` reports
only producer success/shards failure. No timeout or independent aggregate defect.

History write scope adds only UsageStorePlanUtilizationTests.swift. The original
Zai fixture classified windows by duration, including primary-weekly and
secondary-session. Its Claude port instead enters unchanged fixed-role sampling:
primary -> session and secondary -> weekly. Canonical weekly minutes turn the
secondary 300-minute values into weekly [15,25], matching the observed wrong data.
Claude also refuses organization-only identity keys, unlike the original generic
provider; leaving the port unchanged would lose its account-scoped intent.
Use the existing generic component/persistence helper already used by adjacent
generic tests, with an explicit synthetic token-account scope. Keep both original
snapshots, values, weekly/session assertions, file check and polling budget; add
persisted-session/preferred-account/unscoped/provider-isolation assertions. This
exercises retained generic algorithms and persistence without changing production
Claude lane or identity policy. Related history helpers/fixtures are read-only
audit scope; no helper, scale or accounting-limit mutation.

Both repaired SPEND fixtures retain three distinct source IDs: bare Codex,
Claude and scoped `codex:same`. Their configurations name only Codex/Claude;
`same|cache` supplies stable Codex account ownership independently of the changing
Claude fingerprint. Fresh Codex 8 + failed Claude 3 still totals 11 while the
absent third source drops. Ownership replacement still drops stale Claude 3,
keeps Codex 7 + account 2 (9), then retains only the stable failed account beside
fresh Codex 8 (10), with the original failed-source count 2. Both initial loads
require three unique IDs before entering the strict product dictionary. The
auth-rotation case restores Claude as the unrelated provider, keeps its synthetic
Codex credential fixture and both original completion-delay parameter cases,
and adds a cross-provider model assertion. No production overwrite/dedup change.

Audit covers 18 SPEND files (11 changed since base) and seven related history
files. The bounded literal-array scan finds five collapsed provider/input lists
before repair and none after; unresolved variable expressions are not treated
as uniqueness proof. Changed constructor mappings and related history call sites
were also inspected. Other SPEND fixtures use distinct explicit source IDs;
the adjacent generic persistence cases already use the direct helper. Inverted
Codex celebration windows are intentional semantic-lane tests, and the Claude
inverted-window celebration is an explicit negative test; preserve all of them.
Twenty-three read-only audit files remain byte-identical. The generic helper is
unchanged and still enqueues the real shared persistence coordinator.

The two edited files retain all 69 declarations, with one history method renamed
and no removal/skip. Of 233 original expectations, only three source-ID
expectations are corrected to restore the original distinct-source cardinality
and cross-provider intent; the other 230 remain byte-identical. Five expectations
and three fixture guards are added. All money values, both history snapshot
literals, historical assertions, polling/wait budgets and other method bodies
remain exact. Seven retained production blocks match the base, including strict
SPEND apply/ownership/uniqueness logic, history identity keys and Claude fixed
lane sampling. Product source and all other tests stay unchanged.

Identity/preservation audits and 181 documentation links pass under fresh CPU
admission and the nonblocking serial lock. `make check` passes the normal-profile
contract then exits 2 at missing plutil; `make test` exits 2 at missing Swift
before build/discovery/execution. Its owned `.test-fixtures-8g5tco8t` parent is
removed and absence verified. Native formatting/compilation/runtime qualification
remains pending root's automatic exact-head CI; no tools or live probes used.

Source commit `47cfdfcb09037b49b40d7c49b4aabce07c9e8e40` contains the four method
repairs and spec/note. Complete committed inventory confirms product unchanged
at 651 Swift files / 193218 lines, tests 733 / 252418 lines / 10942679 bytes,
and 6570 declarations across 691 files with attributes. This adds 26 test lines
and 1241 bytes, without test additions/removals. The first six checks run with
CPU 10.00–19.50%, available RAM 46.79–47.25 GiB, one serial process and the
nonblocking lock; one fully used core is 6.25% of host capacity. Final evidence
readback is recorded separately. Root's completed prior run discovers the same
6675 IDs/hash on both workers; this is revision-bound, distinct from source
declarations and does not forecast current runtime counts or savings. All prior
cost/history/TTY/privacy proofs, catalog/generators, native/harness/schedule and
frozen handoff evidence remain unchanged. App-size/cold-build comparison remains
unavailable; only evidence follows in the publication commit.

Final evidence coherence passed on committed test blobs: all declared paths,
counts, method/hash proofs and prior accounting/native handoff records agree.
Admission was CPU 13.75% / 46.66 GiB available, nonblocking lock and one serial
process; Git whitespace passed and the owned fixture parent remains absent.

Continuation from root on exact `7c294a614db77df3177e408fcdf4b2cb927fe601`:
run `40171535655` passes changes/lint, all three Linux jobs and the macOS
producer. Shard 1 (`121106055365`) succeeds; shard 0 (`121106055371`) verifies
native complete fingerprints but reports four assertions in two partial-cost
methods, without a timeout. Aggregate was still pending at root's snapshot;
no separate aggregate defect is established. Publication has no other-shard hold.
Existing coordinator remains sole Git owner in the bound product worktree.
Bounded write scope is SpendDashboardPartialCostTests.swift plus the existing
spec/note/comparison; read-only audit scope is that suite plus related changed
Model/DateTruth/Export fixtures. Retain all source/native/harness/schedule/frozen
handoff boundaries and accounting scales.

Source provenance establishes different identity layers: ProviderInput/ProviderRow
use the source ID, while ModelKey and ModelRow use provider plus model name.
The two original partial-pricing fixtures used Claude and Cursor with the same
unpriced model name, so they produced two model rows. Replacing Cursor with a
second Claude source preserved subscription IDs but collapsed the model key.
The grouping implementation is unchanged. Replace only that secondary input
with scoped Codex `codex:secondary`: it stays distinct from bare Codex's priced
model and from Claude's identical unpriced model. Keep every original row/name,
nil-cost, token, partial-pricing and presentation assertion; add explicit source
IDs, model providers and per-model tokens. No production grouping/dedup change,
expectation reduction, test removal or scale adjustment is planned.

The two repaired methods keep all 13 suite declarations and all 73 existing
expectations byte-for-byte, including all four reported model-name/nil-cost
expectations. Six new assertions verify source IDs, model provider identities
and per-model tokens (40/100/100 and 100/100). Both snapshot fixture blocks,
costs, token counts and model names remain exact; the other 11 methods and
all helpers are byte-identical. Test delta is six lines / 427 bytes. Scoped
Codex is a separate subscription source; its unpriced model is intentionally
distinct from the priced Codex model and identical in name to Claude's model,
preserving the original cross-provider grouping proof. No product change.

The bounded four-suite audit keeps the other three suites byte-identical.
Model tests separate currencies, exclude invalid/incomplete sources as intended,
or retain distinct Codex/Claude model peers. DateTruth uses separate currencies
and distinct provider/model keys, including independent malformed-metric cases;
its same-provider rows either have distinct model names or no model rows.
Each migrated Export fixture has one input. No additional repair is indicated
by this bounded audit; it is not whole-repository uniqueness proof. Seven
production blocks, including ModelKey, modelSummary, input/currency summaries,
provider rows and known-cost totals, are exact to base. The prior source-ID
literal audit did not claim provider/model-key uniqueness; this evidence covers
that separate grouping layer explicitly.

Preservation/fixture-key checks and Git whitespace pass with fresh CPU admission,
the nonblocking benchmark lock and one serial process. `make check` passes the
normal-profile contract then exits 2 at missing plutil; `make test` exits 2 at
missing Swift before build/discovery/execution. Its owned
`.test-fixtures-eu4vwhlm` is removed and absence verified. Native formatter,
compiler and runtime results for the repair remain unavailable locally. Retain
all prior accounting/scale/auth/history/TTY/catalog/generator/native/harness/
schedule/frozen-handoff proofs; root owns automatic exact-head qualification.

Source commit `66d8c2387597d2ba1ae7d87f821e3c6c60ea1a08` contains the bounded test/spec/note
repair. Complete committed inventory confirms product 651 Swift files / 193218
lines unchanged; tests 733 / 252424 lines / 10943106 bytes and 6570 declarations
across 691 files. Counts add six test lines / 427 bytes, without test changes
in cardinality or names. Prior run discovery has 6675 IDs at merge checkout
`d2ac6e015ca6e8710c1be0535a3f54d59afc8a98`; it does not forecast the new head.
The first six admitted commands observe CPU 13.56–20.38% and 47.38–47.54 GiB
available, each with one serial process and the acquired nonblocking lock.
One fully used core is 6.25% of host capacity. 181 documentation links pass.

SpendDashboardPartialCostTests was a read-only path in the previous source-ID
audit. That earlier receipt remains bound to its historical revision; this
continuation explicitly qualifies the changed path with the two-method proof.
The other 22 read-only paths from that audit remain byte-identical. Previous
56 exact Cost suites/four adapted suites (29 methods), four critical history
suites and the separate 12 shared day-selection cases remain untouched.
The publication's following commit contains evidence only. App-size/cold-build
comparison and native results for the new head remain pending; no savings inferred.

Final evidence coherence passes against committed test blobs: 13 declarations,
73 exact expectations, six additions, 11 exact other methods, seven base-exact
production blocks, three read-only audit files, all 56 exact Cost suite blobs,
Git whitespace and fixture-parent absence. This readback starts at CPU 22.57%
with 47.18 GiB available, the acquired nonblocking lock and one serial process.

Root continuation on exact `25a69714c9af61e4e094bdd82d232bff6b5c2aa3`,
run `40173875411` / merge `c8148368b2ce23548d76118c15f3fc34b6bc51fd`:
changes/lint/Linux x64/ARM64/musl/producer pass. Shard 0 (`121113822849`)
verifies complete native fingerprints, then reports two extra-usage metric
assertions after 71/85 successful groups, with zero test builds/retries/timeouts.
Root initially held publication for shard 1. Completed fan-in at
2026-10-25 04:14:05 EDT reports shard 1 (`121113822747`) SUCCESS and releases
the hold; aggregate `121115733911` fails only the consequential required macOS
producer-success/shards-failure mismatch. No independent aggregate defect.
Existing sole Git owner/worktree remains bound. Write only
StatusItemExtraUsageMetricTests.swift and this existing spec/note/comparison;
read-only audit the adjacent resolver, settings capabilities, presentation and
pace/combined formatter suites. All product/accounting/native/harness/schedule/
frozen boundaries stay intact.

Exact source trace: the old controller currency shortcut excluded Cursor in
percent/both modes (`provider != .cursor || mode == .pace`). Claude always
returned currency for a valid extra-usage cost in those modes. Cursor's removed
automatic resolver selected the most-used total/subquota; Claude's unchanged
policy prefers primary, then secondary. Removing the Cursor clause does not
change either retained provider's behavior. The ports therefore cannot retain
Cursor integration expectations just by using Claude.
Preserve the original combined-mode 56% assertion via the actual retained
extra-usage window plus shared display formatter, and separately prove Claude
currency output and an explicit primary quota preference with provider cost
still present. Preserve the original fallback 72% assertion with the existing
secondary quota when primary is absent; additionally prove the original
10/72 snapshot correctly uses primary 10 when provider cost is absent. Keep
all original snapshot literals and assertions, with one purpose-correct method
rename, no deletion or product-policy change.

The repaired combined case now distinguishes three retained layers: effective
Claude extra-usage preference returns $56.00; the actual extra-usage rate window
maps the same unchanged 56/100 cost fixture into 56% through shared `.both`
formatting; switching explicitly to primary retains quota 10% despite that cost.
Its nil cadence prevents a fabricated pace. The missing-cost case keeps the
original 10/72 snapshot and verifies configured extra-usage -> effective automatic
-> primary 10. A second snapshot removes primary and reuses the original secondary
window unchanged, preserving the original 72% assertion and proving fallback to
the actual available quota. All four existing expectations remain, including
56%, 72%, Claude $88.80 and reset-time output. Two unrelated methods/helpers and
all original snapshot literal blocks remain unchanged; one combined-case method
is renamed for its shared-formatting/retained-policy scope. No original assertion
is changed to accept the failing output alone.

Bounded audit covers five metric/settings/presentation/pace suites. The adjacent
extra-usage resolver case was also Cursor->Claude, but its 37.5/150 ->25 assertion
uses the shared mapper and remains valid. Claude enterprise/placeholder quota
cases and the explicit capability matrix name retained policy. Presentation
cases pin requested lane fallbacks; pure pace sign/zero cases have no provider
conversion. No other changes are indicated. Scripted checks initially could not
acquire the existing benchmark lock on two nonblocking attempts; no test/check
process or queued waiter started. Continue ready source/evidence work without
claiming those pending checks passed.

The lock became available on the next source-work boundary. Preservation
readback retains all four declarations, four original expectations and every
original snapshot literal, adds 11 assertions, and keeps the other two methods
and shared helpers byte-identical. Test delta: 24 lines / 1683 bytes. Four
read-only audit files remain exact. Eight source blocks match base exactly;
the shared display formatter differs from base only by the previously removed
Copilot example in a comment, with all executable/literal text byte-identical.
The first admitted script failed its overly strict base-byte comparison at that
known comment difference; corrected proof records that exact comment-only delta
and passes. Product source is unchanged by this continuation. The currency
clause's only executable difference from base is the removed Cursor exclusion,
which was always true for Codex/Claude. Missing-cost extra-usage fallback remains
base-exact.

`make check` passes the normal-profile contract then exits 2 at missing plutil;
`make test` exits 2 at missing Swift before build/discovery/execution. Owned
`.test-fixtures-isaknbrb` is removed and absence verified. Documentation links
pass (181). Every admitted command uses fresh CPU/RAM admission, nonblocking
benchmark lock and one serial process. SwiftFormat/SwiftLint/native runtime
remain unavailable locally; no tools installed and no live probes. Existing
Cost/history/scale/account/auth/TTY and native/harness/workflow/schedule/frozen
handoff boundaries are untouched. Root owns exact-publication-head qualification.

Source commit `f92aa420b526db64f2ca6b2213496a19d3b249c0` contains the bounded test/spec/note
repair. Complete committed inventory confirms product 651 Swift files / 193218
lines unchanged; tests 733 / 252448 lines / 10944789 bytes and 6570 declarations
across 691 files. This adds 24 test lines / 1683 bytes, without test additions or
removals. One method name now describes its shared-formatting/retained-policy
proof. Prior run discovery has 6675 IDs at the supplied merge revision; no new
runtime count or savings is inferred. First six admitted commands observe CPU
12.85–17.35% and 47.15–47.46 GiB available, with one serial process and the
nonblocking lock. One fully used core is 6.25% of host capacity. The initial
failed preservation assumption, corrected pass, unavailable native commands and
successful inventory/docs checks are individually recorded in the comparison.
All prior accounting/scale/protected source proofs remain unchanged. Following
publication commit adds evidence only; app-size/cold-build comparisons and native
qualification remain pending root's automatic exact-head workflow.

Final evidence coherence passes on committed test blobs and exact scope: all
counts/method hashes, four read-only audit files, eight base-exact policy blocks,
formatter comment-only delta and all 56 exact Cost-suite blobs agree. Earlier
failed byte assumption is recorded with the corrected pass. Git whitespace and
fixture-parent absence pass. Admission: CPU 17.03%, 47.41 GiB available, one
serial process and acquired nonblocking lock. Native qualification remains pending.

Root numeric continuation on exact `e54c39f353197e5e5fb7852272e67e676b46b473`,
run `40176584648` / merge `1288fd8858d664d1e9b3b1f2b35b337344106edd`:
changes/lint/Linux x64/ARM64/musl/producer and shard 1 (`121121500880`) pass.
Shard 0 (`121121500881`) verifies complete native fingerprints across producer/
worker images, passes 71/85 groups, and reports only the newly added exact
numeric setup guard: 56.00000000000001 versus 56. Original display expectations
in the group pass. No worker build/retry/timeout. Aggregate `121123897388` reflects
that failed shard, with no new behavioral defect. Fan-in is complete; no hold.
Sole owned source change is one assertion in StatusItemExtraUsageMetricTests.swift,
plus existing evidence documents. All protected product/accounting/native/harness/
workflow/schedule/frozen boundaries remain intact.

The unchanged mapper computes `(56 / 100) * 100` in binary64: division rounds
0.56, then multiplication yields one ULP above 56. The new setup assertion was
incorrectly exact. Use a two-ULP bound around 56 for these two elementary rounded
operations; the relative error bound (2u + u²), u=2^-53, is below that allowance.
Missing windows map to NaN so the guard still fails closed. Keep every fixture,
original exact display expectation, other new guard and production value unchanged.
The bounded audit covers only the 11 newly introduced guards: the other ten
compare enums, exact formatted strings, or a copied quota window with no new
arithmetic, so they keep exact comparisons. This corrects a new numeric-test
assumption and does not reduce retained display or quota behavior coverage.

Focused binary64/preservation checks pass: observed error is one ULP
(7.105427357601002e-15 percentage points), and the two-operation error bound
1.2434497875801753e-14 is below the two-ULP allowance 1.4210854715202004e-14.
Exact/observed/two-ULP values pass; three ULPs, missing->NaN, infinities and wrong
quotas fail. This is a Python binary64 diagnostic, not native Swift execution.
The only test-file byte change is that one newly added guard (+36 bytes, zero
line delta); four declarations/15 assertions, original four expectations and
other ten new guards remain. All fixtures, all other file bytes and production
source are exact to the prior head. Normal-profile contract, 181 docs links and
Git whitespace pass. `make check`/`make test` remain unavailable (exit 2) at
missing plutil/Swift before native execution. Owned `.test-fixtures-4b4s0dm4`
is removed and absence verified. Every check starts with fresh telemetry,
nonblocking lock and one serial process. Root retains native qualification;
all accounting/scale/auth/history/TTY/catalog/harness/schedule/frozen proofs stay.

Source commit `257e2282a286b0257c962460fa7cf63a0a9a7b08` contains the assertion/spec/note repair.
Exact old/new committed test-blob replacement proves +36 bytes, zero line/file/
declaration delta; prior complete inventory remains 651 product Swift files /
193218 lines and 733 test files / 252448 lines / 10944825 bytes, with 6570
source declarations. The following commit adds evidence only. No runtime-count,
size or speed savings inferred; native exact-head qualification remains pending.

Final evidence readback passes: exact one-assertion replacement, all other test
bytes/protected proofs, counts/scope, whitespace and fixture-parent absence.
Native Swift/format/runtime qualification remains root-owned and pending.

Root hosted-submenu continuation on exact `612e86ac4569391aa10dd768cb8426538fa82fa7`,
run `40178882812` / merge `36e74a836405bc9498ad7570c9fe2303b595080d`:
changes/lint/Linux x64/ARM64/musl/producer and shard 1 (`121129085811`) pass.
Shard 0 (`121129085816`) verifies complete native fingerprints across older
producer/newer worker images, passes 73/85 groups, and reports only two issues
in `full close preserves native status links and unavailable rows`: the supposed
unavailable row has a hosted cost chart, then full close replaces it. No worker
build/retry/timeout. Aggregate `121131228188` is consequential to that shard,
with no independent defect. Completed fan-in permits publication. Existing sole
Git owner/worktree and explicit Sol Max/default pin remain. Write only the
release fixture plus this existing spec/note/comparison; related source/refresh
fixtures are read-only. No new agents, campaigns, merge, installs or host effects.

The base fixture used unseeded OpenAI for unavailable cost history and seeded
Claude for actual charts. Its migration changed only that unavailable provider
to Claude, which the unchanged shared fixture seeds with a nonempty daily cost
snapshot. `menuWillOpen` hydrates through `appendCostHistoryChartItem`, whose
snapshot/daily guards pass; full close intentionally replaces view-bearing items
with placeholders. Thus both observed failures follow the mistaken fixture state.
The entire HostedSubmenus source and menu-close dispatch are byte-identical to
base; neither native-only link nor unavailable-item release behavior regressed.
Use unseeded retained Codex for the unavailable row, assert its scoped cost
snapshot is nil, and preserve native Claude link and unavailable row title/identity
expectations. Add no-view/provider guards. Codex lookup reads only its own
publication/cache, with no Claude fallback. The adjacent refresh suite already
starts its unavailable case without data and seeds Claude only when proving
arrival; no same mismatch or further edits indicated. All other release tests,
shared fixture literals and product/accounting/native/harness/schedule/frozen
boundaries remain unchanged. Native execution remains required after publication.

Focused preservation/source readback passes: all three test names/declarations,
all 30 original expectations (including the failing method's five), both other
methods and all shared fixture/helper bytes remain exact. Three assertions add
an explicit missing-Codex-snapshot precondition, absent hosted view and correct
Codex tooltip; the only other changes are that provider correction and its
comment. Test delta is four lines / 306 bytes. Six read-only source/refresh paths
and all 56 exact Cost suite blobs remain unchanged. Base-exact proof covers the
entire hosted submenu implementation, menu-close dispatch and Codex scoped lookup.
No production, architecture-catalog, parser-generator, harness or workflow edits.

`make check` passes the normal-profile contract, then exits 2 at missing plutil;
`make test` exits 2 at missing Swift before build/discovery/runtime. Owned
`.test-fixtures-9o70u458` is removed and absence verified. Documentation links
pass (181). Each check uses fresh telemetry, the acquired nonblocking benchmark
lock and one serial process; observed CPU is 27.80–49.84% with 45.30–45.76 GiB
available (one fully used core is 6.25% of host capacity). Native formatter,
compiler and runtime remain unavailable locally. Root owns exact-head automatic
qualification; partial failed prior runs prove no complete-suite or size/speed
savings. All retained accounting/scale/history/auth/TTY/fallback proofs stay.

Source commit `5c36fb289b1a35bdbddc6f8d5b3093422fbd4090` contains the bounded test/spec/note repair.
Complete committed inventory confirms product 651 Swift files / 193218 lines
unchanged; tests 733 / 252452 lines / 10945131 bytes and 6570 declarations
across 691 files. Four test lines / 306 bytes add guards without removing or
renaming tests. The following commit adds durable evidence only. All prior
historical proof records retain their original revision bindings. Full native
qualification and comparable app-size/cold-build measurements remain pending;
no timing, runtime count or savings inference from this partial run or fixture edit.

Final evidence coherence passes on the committed fixture, original assertions,
base-exact cleanup/lookup blocks, six read-only paths, 56 exact Cost blobs,
inventory, scope, whitespace and fixture-parent absence. Admission: CPU 14.81%,
46.18 GiB available, one serial process and acquired nonblocking lock. Native
exact-head qualification remains root-owned and pending.

Root switcher-layout continuation on exact `3001c20200c7e6bf5890a77aa5570fb0b8818c7b`,
run `40181633949` / merge `2f344b4d7ae6e61662c8b7cc4a105c11da2117c9`:
changes/lint/Linux x64/ARM64/musl/producer and shard 1 (`121136555143`) pass.
Shard 0 (`121136555118`) verifies complete native fingerprints, passes 74/85
groups, and reports only stale frame count 4 (actual 3) and row height 36 (actual
30) in the quota-present overview geometry case. No worker builds/retries/
timeouts. Aggregate `121138347354` is consequential, not an independent defect.
Completed fan-in permits publication. Existing bound worktree, sole Git owner,
Sol Max/default pin and all product/protected boundaries remain. Write only
StatusMenuSwitcherLayoutTests.swift plus this existing spec/note/comparison;
five related source/quota-fixture paths stay read-only. No additional agents,
reviews, hosted campaigns, watch/poll, merge, installs or host effects.

Source trace: base providers Claude/Grok/Cursor plus overview yielded four
segments. Migration keeps Claude/Codex plus overview, yielding three. The
unchanged switcher stacks icons only above three segments; button height is
36 for the former stacked single row and 30 for inline layout. These choices
never consult quota data. This fixture supplies 50 directly through
weeklyRemainingProvider for every provider; it has no UsageStore snapshot or
metric preference to lose. Overview deliberately has no indicator. Retained
provider IDs resolve through firstPartyProvider, so both Codex and Claude still
receive genuine quota tracks/fills. The entire SwitcherViews source is base-exact.
Replace the two obsolete count/stacked-height expectations with the supported
three-segment/30-point inline contract. Preserve exact height/minY/maxY equality,
and add explicit all-retained-provider, one-row, real visible 50% bars and
per-provider bar-bounds proofs. Do not fabricate a third provider to reach a
removed inventory state. The adjacent click/refresh/selected-provider quota
fixtures preserve distinct retained IDs, quota values/updates and visibility;
the other three layout methods already assert valid inline behavior and stay exact.

Focused preservation passes: all four test names/declarations remain. Only the
first method changes, with import/type setup for an explicit provider inventory.
Its two count/height expectations are updated for the proven inline geometry;
all 18 other existing expectations, including exact equal height/minY/maxY,
remain unchanged. Twelve assertions add complete retained-provider membership,
one row, actual segment height, two visible 50%-filled tracks and nonzero track
width / exact 2-point height / containment in each provider frame. Quota callback
and all original fixture literals remain. The other three methods are byte-exact.
Five read-only paths and all 56 exact Cost suite blobs remain unchanged; full
production SwitcherViews source is byte-identical to base. Test delta: 18 lines /
999 bytes, without test addition/removal, skips or tolerance changes.

`make check` passes the normal-profile contract then exits 2 at missing plutil;
`make test` exits 2 at missing Swift before build/discovery/runtime. Owned
`.test-fixtures-5tg_iru0` is removed and absence verified. Documentation links
pass (181). Each command uses fresh telemetry, the acquired nonblocking benchmark
lock and one serial process: CPU 13.21–16.35%, RAM 46.50–46.58 GiB available;
one fully used core is 6.25% of host capacity. No tools installed. Native formatter,
compiler/AppKit geometry execution remain unavailable locally, with exact-head
qualification owned by root. Product/catalog/generator and all retained accounting/
scale/history/auth/TTY/fallback/native/harness/workflow/schedule/frozen proofs stay.

Source commit `40c8c2287405a448f3aa8c1259901c8dc78801c5` contains the bounded test/spec/note repair.
Complete committed inventory confirms product 651 Swift files / 193218 lines
unchanged; tests 733 / 252470 lines / 10946130 bytes and 6570 declarations
across 691 files. Eighteen test lines / 999 bytes add supported geometry proofs,
with no test addition/removal/rename. The following commit adds evidence only.
Prior source/runtime evidence remains revision-bound. Root owns complete native
qualification; no runtime-case, speed, app-size or cold-build savings inferred.

Final evidence coherence passes on the committed fixture: four unchanged test
identities, 18 exact prior assertions, two source-justified count/height changes,
12 added quota/geometry assertions, five read-only paths, 56 exact Cost blobs,
counts/scope, whitespace and fixture absence. Admission: CPU 14.91%, 46.58 GiB
available, one serial process and acquired nonblocking lock. Native exact-head
qualification remains root-owned and pending.

Root account-override continuation on exact `0e7aa206e18cd84b8f4c9d351a13047ab1af9e75`,
run `40183666633` / merge `82ec5f567082ad918dde872cea4060b6c10645d4`:
changes/lint/Linux x64/ARM64/musl/producer and shard 1 (`121142590944`) pass.
Shard 0 (`121142590990`) verifies complete native fingerprints across old
producer/new worker images, passes 77/85 groups, and reports only `.auto` versus
`.manual` in the app cookie-account snapshot override case. Group: 46 tests /
4 suites; no worker builds/retries/timeouts. Aggregate `121144940578` is
consequential, not independent. Fan-in is complete; no publication hold. Existing
bound worktree, sole Git owner and Sol Max/default pin remain. Write only that
precedence test file and the existing spec/note/comparison; related source and
three credential/cookie fixture suites remain read-only. All protected product,
accounting/scale/history/auth/TTY/fallback/catalog/native/harness/workflow/schedule/
frozen boundaries stay. No new agents/reviews/campaign/watch/merge/install effects.

Source trace: the original Cursor fixture used the shared cookie resolver, which
forces manual mode whenever a selected/override cookie account exists. Claude's
base-exact app snapshot instead preserves configured cookie source when its saved
account list is empty. It still resolves the provider-matching override first,
normalizes its header and suppresses configured credential fallback when an
account exists. A nonempty saved Claude account list causes manual mode, while
its selected ID is not mutated by snapshot construction. Hence replacing Cursor
with Claude did not preserve the old mode-forcing precondition. Startup detection
defaults to disabled under tests, and only changes provider enablement; it is
not the cause. No product-routing regression is established.

Keep the original manual/header/empty-store assertions with explicit manual mode
for the empty-store Claude override. Use memory-only defaults/cookie/account
stores, synthetic workspace config, a no-op disabled Keychain policy, explicit
no-startup-detection and watcher cleanup in this one fixture. Then save a distinct
Claude account, set configured mode back to auto, and prove the same explicit
override wins without changing saved IDs, active index, source or configured
header. Verify a foreign-provider override cannot replace the saved Claude
account and cannot enable Codex's disabled cookie mode or replace its separate
configured header. All original assertions and synthetic account literals remain;
only this method changes, with no production policy edits or test removals.
Adjacent generic resolver, CLI/Claude routing, malformed-account fail-closed and
credential-routing fixtures preserve their distinct supported preconditions.

Focused preservation passes: all 26 test names/declarations and 83 existing
expectations remain exact, including the three originally failing-method checks.
Only that method changes (+40 lines / 2468 bytes); all other methods/helpers and
the original override account initializer are byte-identical. Eighteen assertions
add web routing, non-mutation of configured headers/source, distinct saved-account
precedence and unchanged saved IDs/active index, foreign-provider rejection and
Codex's disabled-cookie/header isolation. Fourteen read-only source/fixture paths
and all 56 exact Cost suite blobs remain unchanged. Base-exact proof covers
Claude app cookie snapshot, shared cookie resolver, credential normalization and
provider-matching override dispatch. No production/catalog/generator changes.

`make check` passes the normal-profile contract then exits 2 at missing plutil;
`make test` exits 2 at missing Swift before build/discovery/runtime. Owned
`.test-fixtures-zxeebxk8` is removed and absence verified. Documentation links
pass (181). Each command uses fresh telemetry, the acquired nonblocking benchmark
lock and one serial process: CPU 19.24–31.68%, RAM 46.49–46.68 GiB available;
one fully used core is 6.25% of capacity. Native formatter/compiler/runtime are
unavailable locally; no tools installed or real account/credential probes run.
Root retains exact-head qualification. Accounting/scale/history/auth/TTY/fallback
and native/harness/workflow/schedule/frozen proofs remain unchanged.

Source commit `b9336921c18bfac9a4b71cd67c134ccafe2bdcd5` contains the bounded test/spec/note repair.
Complete committed inventory confirms product 651 Swift files / 193218 lines
unchanged; tests 733 / 252510 lines / 10948598 bytes and 6570 declarations
across 691 files. Forty test lines / 2468 bytes add supported override/isolation
proofs with no test addition/removal/rename. The following commit adds evidence
only. Prior source/runtime evidence remains revision-bound; root owns complete
native qualification. No runtime-case, size or build/speed savings inferred.

Final evidence coherence passes: exact one-method boundary, all 26 test identities
and 83 original assertions, 18 added precedence/isolation guards, 14 unchanged
read-only paths, base-exact routing, 56 exact Cost blobs, counts/scope/check
classifications, whitespace and fixture absence. Admission: CPU 25.87%,
46.45 GiB available, one serial process and acquired nonblocking lock.
Native exact-head qualification remains root-owned and pending.

<!-- codex-section:end work.slim-codex-claude-product#evidence -->
