# Product harness handoff

The two patches are frozen for transfer to the product Git owner. PR40 remains
at 19749e9e59c41d5a345cfcd8256add571755dbff at this handoff. Its urgent runner-image
identity repair is a separate change; neither patch changes that equality check.
No patch was applied and no Git state was mutated in another worktree.

1. Apply 01-product-independent.patch after the product removes the actual Core
   resources/runtime and updates the generated Swift comments. Its exact base is
   91bd5fb4af704da9181212bea636d527a058e615. Its17 paths and four deletions are
   enumerated in manifest.json. The ci.yml hunk ONLY removes the obsolete
   TypeScript lint-tool argument; it contains no producer/shard change.
2. Merge the qualified compile-once19749e9 descendant into the product, then
   check and apply 02-after-compile-once.patch. Its exact recorded base is
   19749e9e59c41d5a345cfcd8256add571755dbff; recheck on the actual integrated head,
   particularly test_swift_test_artifact.py if the urgent diagnostic repair adds
   a fixture. It removes the obsolete worker JSC route before deleting its engine
   wrapper and four wrapper-only fixtures. Seven exact paths are in manifest.json.
3. Root separately integrates nightly 0110a56430470106ad7ffed6c96707d3eb5cc636:
   daily 05:00 America/New_York, normal profile, separate concurrency. Preserve
   normal/full profile choice and the required producer/shards/aggregate contract.

Patch01 alone does not qualify the old manual full-JSC route after product source
removal: that precompile workflow consumer remains obsolete until compile-once
plus patch02 (or a separately coordinated resolution) is integrated. Do not claim
full-route green from patch01 alone. Product-owned removal docs still need their
obsolete plugin script/config references reconciled. Historical evidence stays.

Both final patches passed git apply --check against exact task-owned base-file
fixture trees. The combined desired harness passed 90 artifact/evidence/isolation
fixtures using a synthetic empty full-only partition. Packaging/launch fixtures:
17 passed; relocation contract fixtures:18 passed. Product-path, strip,
stubbed-signing, Info.plist, checksum, shell syntax and 300 local doc-link checks
passed. These are fixture/source results, not actual product/native proof.
make test and make check were attempted and failed because Swift and plutil are
unavailable. No installation, real signing, Mac sandbox, app/helper execution,
resource load or packaged runtime validation occurred here. The source generator
--check, actual profile/discovery validation and native CI require application to
the real integrated product head and matching product-owned generated Swift.

Core resource presence derives from current tracked source, never stale .build.
Legacy reviewed builds retain strict resource proof and negative controls. Slim
builds explicitly report forced app resource proof unavailable: direct/symlink
CLI relocation under existing containment is distinct from normal bounded app
liveness. KeyboardShortcuts and icon presence checks remain; these checks do not
prove deterministic consumption of non-Core resources. Signing/identity,
framework/widget and cleanup contracts are retained. No replacement smoke API.

SHA256SUMS covers both patches, manifest.json and this README. Retain these
workspace files until root confirms consumption; the creating lane owns exact
cleanup. The application paths are quiescent for product-owner transfer; only
PR40's separate urgent CI diagnostic repair may touch its own artifact test file.
