# Two MobileDevice weak imports — exact boundary proposal

Authority effect: none. Status: proposal only; no admission activated.
Base/head: `4d88540d0960a055d881156957296c34f65826a9`, PR40.
Evidence: run `40143266253`, producer `121019287928`, saved producer log;
`mobiledevice-weak-import-evidence.json` SHA256
`e154953ccfad6e32c5c2f00d594e18670da7fdf2effe1a140a35e4122a215cdb`.

## Exact declarations

The nontruncated two-record snapshot binds both imports to MobileDevice ARM64e
subtype `2147483650`, whole-file SHA256
`87490526530f31bc31ee3f981a9b625540996aa67606cc4fb67b019502e4aad8`:

- `/Library/Apple/System/Library/PrivateFrameworks/DeviceInterface.framework/Versions/A/DeviceInterface`
  exactly hashes to `007b89b1d29ed72a2fb9a48c74264545f343b4172db93cacb128c3be46822adb`.
- `/Library/Apple/usr/appleinternal/lib/libMobileRestoreInternalExtensions.dylib`
  exactly hashes to `7b64426e60ed950a9c11fbc008a2006774e7371e561d7d2d2d4ffa9b1e90c4f2`.

These two digests identify install-name strings, not dependency contents.
Both declarations are weak and are not dylinkers. Actual target presence,
canonical paths and alias layout remain uninspected. The DeviceInterface
selected-Xcode framework overrides were observed missing; resolution stopped at
its rejected raw path. The second import's overrides and raw target were not
resolved. Do not infer their absence from a name, weak flag or diagnostic batch.
A public analysis supplied a candidate spelling; only independent equality to
actual runner declaration hashes establishes the identities above.

## Proposed admission and weak-load contract

Admit exactly the canonical root
`/Library/Apple/System/Library/PrivateFrameworks/DeviceInterface.framework`, with
only canonically contained declared nested native dependencies, existing whole
file hashes and recursive closure. Require the root canonical and reached leaves
regular/contained; no parent or sibling admission or directory enumeration.

Separately admit only the exact leaf
`/Library/Apple/usr/appleinternal/lib/libMobileRestoreInternalExtensions.dylib`.
Use source-defined exact-file membership, never a directory-prefix root. Require
canonical existing ancestors and exact canonical regular leaf if present. Any
ancestor/leaf symlink escape or unreviewed alias stays unsupported; no alias
exception is proposed for either new path. No sibling, child path, alternate
spelling, parent directory or internal library collection is admitted.

Preserve the current ordered selected-Xcode/test override search. Only if that
search reaches one of these admitted paths may it perform its bounded fixed
metadata/cache lookup. A present file receives full SHA256, supported Mach-O and
all ARM64-variant recursive dependency checks. Never omit it because it is weak.

Permit recorded weak absence only after genuine missing-file/component evidence
on that admitted path, canonical/no-escape validation of existing ancestors and
a negative bounded cache-membership query for the exact candidate. A cache-only
external dependency with unavailable file/closure evidence stays incomplete;
missing disk bytes must not be silently relabeled absent when the cache contains
it. Access errors, malformed/wrong-type paths, unsupported data, policy refusal,
unknown cache evidence and caps remain incomplete, never absence. Keep the
existing weak edge with empty targets only for proven absence. Both hosts
independently recompute present/missing outcome, hashes and edges; differing
presence or bytes must reject fingerprint equality.

Apple's primary [JustInTimeLoader](https://raw.githubusercontent.com/apple-oss-distributions/dyld/main/dyld/JustInTimeLoader.cpp)
sets canBeMissing from the weak-link attribute and searches for a dependent
loader. Its [Loader](https://raw.githubusercontent.com/apple-oss-distributions/dyld/main/dyld/Loader.cpp)
can return no loader for an optional dependency after search. This permits actual
absence; it does not establish that an uninspected dependency is absent. Apple's
[weak-linking guide](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPFrameworks/Concepts/WeakLinking.html)
also requires guarded use of unavailable symbols. Do not invoke the loader's
cache-resident weak-edge special case to discard these declarations without
matching evidence; retaining the conservative audited closure is deliberate.

Keep static new framework/exact-file policy in host context. Reuse fixed native
APIs, current query/file/hash/component/time caps and no-injection rules. No new
API, executable launch, full-cache/system scan, SDK/host change or private user
store access is part of this proposal. Preserve the early producer gate and all
original incomplete-host/postbuild/worker fallback and source/run/integrity gates.

## Verification before any approved publication

One unchanged ARM64e two-weak-import fixture must reject 4d88540 and exercise both
present, one/both genuinely absent, cache-only and unknown/error outcomes on the
candidate. Preserve full hashes, recursive nested bytes and presence equality.
Add exact-file sibling/child/prefix refusal, root/ancestor/leaf escape, nonregular
file, no rejected-target I/O, unsupported third weak import and real-collector
compiler-sentinel negatives. Reuse the affected deduplicated union under fresh
admission/nonblocking lock. Fixtures cannot prove the real two targets' presence
or complete native runtime compatibility. Root remains sole hosted watcher.

Production source/remote remain 4d88540. Existing MobileDevice alias, four approved
roots, nine transferred residuals, frozen patches and daily normal schedule are
unchanged. No test, native probe, hosted run or new source publication occurred
for this proposal. Further unread dependency subtrees remain unknown.
