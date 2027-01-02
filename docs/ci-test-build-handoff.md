# Compiled macOS test handoff

Selected macOS CI runs compile once in `swift-build-macos`, then run the existing
`swift-test-macos (0, 2)` and `swift-test-macos (1, 2)` checks from that build.
All three selected checks and `lint-build-test` must pass. Draft deferral still
leaves qualification incomplete. No check or compiler coverage becomes advisory.

The producer runs the isolated `Scripts/test.sh --export-build <directory>` path:
SwiftPM test build (`swift build --build-tests --disable-index-store`), test
discovery, and an export-pruned `.build` archive. Only this
job restores the existing source/toolchain/profile-qualified build cache (a shard
restores the same key read-only solely for a macOS build skew rebuild), and it
saves a new entry only on `main` pushes and manual `seed` campaigns. Pull requests
restore `main`'s latest entry; their branch-scoped entries served no other pull
request and evicted the shared cache budget. SwiftPM validates cached inputs
normally. Only superseded pull request runs cancel in-progress CI. A newer
push to `main` can replace a pending push while the active run finishes.
After a successful build and export, eligible producers record input mtimes
and save the SwiftPM cache before artifact upload and the final macOS lint
check. Recording updates only the on-disk `.build` tree. The exported manifest
and archive are already complete in a separate transfer directory.

Swift formatting and locale checks (`lint-macos`) run on the producer, in the
background beside the build: `needs: swift-build-macos` waits for the whole producer
job, so moving the step after the upload alone would not start the shards sooner.
The formatter installs synchronously first so nothing writes under `.build` while it
is compiled and archived; a step after the upload waits for the check and fails the
producer (and therefore the aggregate) on any lint failure. The macOS Xcode selection
uses `DEVELOPER_DIR` and does not change the runner's global selected Xcode.

SwiftFormat stays on macOS because the Linux binary hit per-rule timeouts on
the full source tree. The producer still runs `swiftformat Sources Tests --lint`
on every selected build. Its separate cache file lives in runner temporary
storage, outside both `.build` and the transfer directory. Only successful
`main` push producers publish it after lint passes. Other runs can restore
the latest entry for the same architecture, formatter pin and configuration,
except manual `cold` runs. SwiftFormat checks each file against its cached
content and options. A miss runs the full formatter.

Each worker downloads the producer's immutable artifact ID from the current run
and invokes `Scripts/test.sh --use-build <directory>`. Before Swift test execution,
it verifies the producer manifest hash passed through job outputs, the archive's
SHA256 and size, source commit, Package.swift/Package.resolved/profile-manifest
hashes, selected profile, workflow run/attempt/ref, toolchain, ARM64 architecture,
runner compatibility, and canonical checkout path. Discovery must exactly match the
producer's complete test-ID list. Invalid or missing handoff data fails; the only
worker compilation fallback is the macOS build skew described below. Invocations
without either handoff flag retain the existing conservative build and Sparkle
discovery recovery.
Use **rerun all jobs** after a failure: a worker-only rerun cannot accept the
producer's artifact from an earlier attempt.

Hosted runners with the same label can receive different macOS builds during
an image rollout. The producer records its macOS build (also part of the artifact
name) and each worker compares it with its own before downloading the archive.
Matching builds (`mode=handoff`) proceed to artifact and native compatibility checks.
On a well-formed mismatch an ordinary shard (`mode=rebuild`) skips the download,
restores the producer's SwiftPM cache key read-only (with content-verified mtime
replay), compiles through the conservative non-handoff path and runs its unchanged
shard partition. It records `fallback: rebuilt` with both builds in a warning
annotation and the job summary. Malformed or missing build evidence still fails,
and every non-OS-skew handoff error stays fatal. Manual campaigns keep strict
refusal (both builds reported, rerun all jobs) so measurements stay comparable.
On December 11, 2026 producer/shard build skew cost three full reruns (54 minutes).

Ordinary macOS jobs time out after 20 minutes (producer build step 16, shard test
step 17, including a skew rebuild). Recent ordinary producers took 5-13 minutes
and shards 6-9 minutes. Manual campaigns, which may run every selection on one
shard with one group per process, keep 45-minute jobs.

Runner image revisions are retained as provenance. Different revisions require
matching native OS build and dyld shared-cache UUID, selected SDK/toolchain/helper
hashes, and the complete declared runtime dependency closure. The worker checks
native host context before extraction and recomputes closure in its owned staging
tree before installation or Swift test discovery. Host-context errors identify
which fields differ. Unsupported/incomplete evidence retains the original
exact-image gate; a complete fingerprint mismatch fails even on equal images.
Known loader/toolchain overrides are rejected. Mode and native
collection durations are logged separately. See the [native compatibility contract](engineering-specs/compiled-test-native-compatibility.md)
for fixed APIs, contained roots, parser/collection limits and current proof gaps.
Implementation and portable fixtures do not establish native hosted success.

The worker handoff archive prunes compiler- and VCS-only intermediate directories
at export time (`*.build/`, `ModuleCache/`, and `index/` under build-configuration
directories, `.build/repositories/`, and `.build/checkouts/*/.git/`) while leaving
the producer's on-disk `.build` untouched for incremental Actions caching and
`ci_macos_input_mtimes.py`. The archived build tree preserves SwiftPM descriptions
and dependency state (including non-`.git` `.build/checkouts/`), XCTest products,
built CLI/probe/replay tools, resources, dynamic frameworks, `artifacts/`, and
internal symlinks. Export rejects any kept symlink whose target was pruned, and
absolute internal links are normalized to relative links in the archive. This is a
**same-path handoff**, not a generally relocatable XCTest
distribution. Requiring the same path preserves absolute SwiftPM and generated
resource-accessor paths, plus source-relative fixtures. A future toolchain or
runner layout mismatch requires a new successful producer; it must not be ignored.

Archive extraction accepts only contained `.build` regular files, directories,
and relative symlinks. It rejects traversal, duplicate paths, links outside the
build tree, hard-link headers, devices, privileged modes, and members below links.
Files are written into a new workspace staging directory; symlinks come last.
The verified tree is installed only when the worker's `.build` is absent.
Metadata is never evaluated as commands.

Transfer roots and extraction staging are unique workspace children. Transfer
roots use a visible `swift-test-build-` prefix because the artifact action excludes
hidden directory ancestors. Upload selects only the owned `manifest.json` and
`build.tar.gz`, with hidden files excluded; no workspace-wide glob is used. Archive
limits are 4 GiB compressed, 12 GiB expanded, 200,000 members, and 16 MiB manifest;
packaging/restoring checks available disk space with a 2 GiB residual reserve.
These are conservative admission limits, not measured runtime sizes. Producer
archive staging and worker downloads are removed by unconditional job cleanup.
Workers remove their owned restored build after test descendants drain; an
unproved drain or changed directory identity fails cleanup and preserves it for
runner teardown. A failed test retains its original exit status if cleanup also
fails. Uploaded build artifacts expire after one day. Producer `.build` remains
owned by the existing bounded GitHub cache and hosted runner lifecycle.

Normal/full profile controls and manual group/shard/cache controls are preserved.
After product removal, both supported profile controls use the same retained
test targets without plugin engine passes. Full-profile handoff still verifies
its exact profile identity and uses only `--skip-build`. The daily 05:00
America/New_York (EST/EDT) normal nightly uses the same producer and shard route
with separate concurrency; scheduled triggering becomes effective on the default
branch. When an earlier run already succeeded for the exact same SHA with every
platform covered (a scheduled run, or a `main` push whose macOS route and all
three Linux jobs ran and passed), the `changes` job selects no platform jobs and
records the reason; lint and the aggregate still run. A path-gated push that
skipped a platform does not count, and a failed or unavailable lookup runs the
nightly in full.

Ordinary CI partitions selections into groups of 24 and packs the groups onto
the two shards by recorded cost: longest group first onto the less-loaded shard,
ties to the earlier group and lower shard. `Scripts/test_shard_weights.json`
records median hosted `macos-26` wall milliseconds per selection plus a per-group
startup share; a group costs the sum of its selections, and a selection without a
recording costs the recorded mean, so a new group weighs its size. With no recorded
selection at all the groups stay round-robin. Every shard keeps its groups in
discovery order, and the campaign `verify` step reproduces the same partition.
Recorded December 2026 medians predict 277.0 s / 276.4 s of shard execution
instead of round-robin's 299.5 s / 254.0 s. Refresh the recording from passing
`main` shard logs when suites move materially. Each shard then runs three
consecutive groups of its own (up to 72 selections) per fresh
`swift test --skip-build` process, so launches drop from about 15 to 5 per shard. The watchdog stays 360 seconds per group
(`max(120, 15 × group size)`), multiplied by the groups sharing the process. A
timed-out process retries its selections one at a time, each with the per-group
watchdog. Three groups can take 18 minutes to time out, longer than the 17-minute
test step, and a stopped `swift test` loses its buffered output. So the runner also
reads the event stream of each process and names the running Swift Testing test in
the progress line it prints every 30 seconds. For the few XCTest classes, which have
no event stream, the line says only that no Swift Testing test is running. Each process costs about 4 seconds of hosted startup (December 2026
logs: wall time minus the reported Swift Testing run); four selections per process
had spent about half of shard execution on startup. Manual campaigns may select
4, 12 or 24 and always run one group per process.

Short helper commands (toolchain/`xcrun` probes, `git` identity checks) are
polled with a backoff that starts at 10 ms and doubles to the former fixed
0.5-second interval, so each one no longer costs at least half a second.

The build and shard summaries/logs distinguish test-build, discovery, archive
packaging/restore, and execution seconds. GitHub job-step timestamps supply
upload and download time separately. Sum the producer and both workers' actual
job durations for macOS runner-minutes; measure the producer-to-final-worker
critical path and queue intervals separately. A historical baseline at a different
revision is not a controlled same-source cache or speedup measurement.

## Incremental producer builds

A fresh checkout gives every tracked file a new mtime, so a restored `.build`
used to recompile nearly everything (1,332 of about 1,350 files, 591 s, on a
cache hit). Before saving the `main` cache, the producer runs
`Scripts/ci_macos_input_mtimes.py record` immediately after the successful
build. It stores the SHA-256, size and nanosecond mtime of each tracked regular
file and each resolved dependency source under `.build/checkouts` (excluding
`.git`; an archiver that drops sub-second mtimes would otherwise make every
dependency module look edited) in `.build/codexbar-input-mtimes.json`
together with a binding: architecture, toolchain ID, `DEVELOPER_DIR`, SDK
version/build, `swift --version`, `Package.swift`/`Package.resolved` and profile
manifest digests, test profile, build command and workspace path.

After a restore, `restore` replays a recorded mtime only for a file at the same
path whose size and SHA-256 are unchanged and whose recorded time is not in the
future. Edited, new, renamed and deleted files keep their checkout mtime and
rebuild with their dependents through the Swift driver's normal incremental
graph; generated files live in `.build` and stay SwiftPM's responsibility. Any
binding drift or malformed record replays nothing, which is the previous
full-rebuild behavior. The Swift driver separately rejects changed frontend
arguments. The step summary reports applied, changed, new and refusal counts.

Local qualification (Mac mini, Swift 6.4.2 `--build-system native`, fresh
re-clone at the same path with `.build` restored from a tar archive, so every
source has a new inode): cold build 1,430 compiles in 173 s; identical inputs
1 compile (generated test discovery) in 10.5 s; a one-line behavior edit in
`CodexBarCore` 2 compiles in 9 s with the new literal present in the rebuilt
object and linked test bundle; toolchain, `Package.resolved` and profile drift
each refused replay. Before dependency sources were included, the local archive's
truncated sub-second mtimes rebuilt dependency modules (96 compiles, 26 s).
Recording after any step that rewrites source mtimes would make the record
disagree with the Swift driver's build record and cost a rebuild, never a stale
result, so the step runs directly after the build.

## Manual producer cache diagnostics

On a manual `seed`, `warm`, or `cold` run, the producer prints one JSON
readback after cache restore and before the existing warm-hit gate. A blank
cache action output reports `miss-or-unset`, a literal `false` reports `non-exact` (a prefix
match or an unavailable cache service), and unexpected values report
`malformed`. Check the restore
step outcome alongside that value. A skipped restore with blank output in
the cold arm reports `bypassed`. The separate `.build` status distinguishes
verified absence from a directory, an unexpected file or link, or unreadable
metadata. A cache match alone does not prove the compiler reused its outputs.

Compare the SDK and toolchain identity, workspace and default ARM64 debug
module-cache locations, and nanosecond mtimes and SHA-256s of the named
app/test sources and the swift-log manifest when its checkout exists. The
checkout HEAD is recorded separately. A module-cache override is flagged
without disclosing its value. The producer reports restore, build/export
and upload outcomes separately. Use GitHub job-step timestamps and the
existing build/discovery/export counters for the corresponding elapsed times.

For a controlled comparison, use the same source revision, profile and shard
controls in all three arms. Driver decisions are missing from this readback.
If the snapshots leave the cause unresolved, a follow-up campaign needs
SwiftPM/llbuild dirty-input or Swift driver scheduling reasons from the actual
build. First qualify a collection mechanism that preserves the compile inputs,
then use it identically across seed, warm, and cold and compare the reported
input or rule invalidations against the snapshots.
