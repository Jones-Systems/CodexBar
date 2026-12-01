# MobileDevice fixed alias proposal — not activated

Base/head: `05519fd74561d16156f81de7b19ea9cad8f3485d`, PR40.
Root-owned run `40141076460`, producer `121012806567`, establishes the first
source link and complete canonical path. The saved producer log is bound in
`mobiledevice-alias-boundary-evidence.json` (SHA256
`74a8028ce61f4950f0809a89c269ca240aab38374a68ec3e7b548c6d8628a8a5`).

## Exact observed identity

Source framework: `/System/Library/PrivateFrameworks/MobileDevice.framework`.
Its raw relative target is exactly
`../../../Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework`
(ASCII bytes; SHA256 `07f8a0bffc980890bdef20b697b173e9cc32e5a01ca0b8d855b25c6003506769`).
Lexical normalization gives exactly
`/Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework`
(SHA256 `ac888c17d1c5d8148858ac86815997ebd61e036f7c934678bb5574abf8cf8d39`).
The complete observed canonical binary path is
`/Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework/Versions/A/MobileDevice`
(SHA256 `4f608c6a4ce73221c54703c8537fa301d34df138169be8b329de19d6033cbc16`).
All three locally recomputed hashes match actual bounded runner metadata. The last
hash identifies a path string, not binary contents. This verification performed
no target binary read/hash, native API call, native execution or new hosted run.

## Proposed source-defined boundary

1. Add exactly this canonical MobileDevice framework root alongside the three
   existing reviewed roots, and exactly this source-framework alias mapping.
   No parent, sibling, alternate Developer/MobileDevice root, manifest-provided
   root or arbitrary resolved-target exception is admitted.
2. On a reached logical path under the source alias, require the source parent
   itself canonical and the exact framework component a symbolic link. Read at
   most its one bounded raw target and require exact byte equality with the
   observed relative literal above. Its lexical target must equal the fixed
   canonical framework root. Reject equivalent absolute or alternate relative
   spellings; no path-name-only equivalence.
3. Require the fixed target root itself canonical, with no escaping/chained root
   alias. Preserve the requested relative suffix. Resolve that file only under
   the approved target framework and require canonical containment and a regular
   leaf before opening/hashing/parsing it. Contained version/nested-framework
   links are allowed under existing containment rules; root, leaf and sibling
   escapes remain rejected. All other system-root escapes use the unchanged
   generic rejection. Missing alias/root/required file remains incomplete proof.
4. Full-file SHA256, supported Mach-O/slice checks and recursive declared native
   dependency traversal apply to every reached target image, including contained
   nested framework/dylib dependencies. Do not enumerate this framework or its
   parent, read rejected destinations, or ignore unsupported dependencies. Use
   full file identities for this alias and canonical target, rather than letting
   the system-cache membership shortcut bypass the fixed mapping or file hash.
5. Keep the fixed mapping policy in the host context, available for the existing
   pre-extraction host comparison. Bind each actually validated alias to its
   canonical image's fingerprint entry using a sorted, closed alias record
   (logical framework, exact raw-target SHA256, canonical framework). Independently
   recompute it on producer and worker. Do not add late observed fields to host
   context, which would invalidate its earlier pre-extraction comparison. Whole
   fingerprint equality must reject changed link layout or nested image bytes.
6. Keep current fixed budgets and no-injection rules. Validate only reached paths;
   share the existing time budget, with one bounded alias metadata lookup and no
   scanning. Keep complete-host/incomplete-selected-tool failure before producer
   compilation; retain unavailable-host exact-image fallback, postbuild/worker
   incomplete-evidence fallback and differing-image rejection. Preserve staged
   closure verification before install/discovery/Swift execution and every
   source/run/attempt/profile/toolchain/architecture/integrity boundary.

## Affected verification before publication, if activated

Use one unchanged exact observed layout regression against 05519fd and the
candidate: old source rejects the escape; new source may complete only with this
mapping and a fully supported declared closure. Add negatives for different raw
link bytes, equivalent absolute spelling, wrong framework/sibling, canonical-root
or leaf symlink escape, missing alias/target, changed nested file bytes and alias
fingerprint mismatch. A sentinel must prove no escaped target file I/O before
fixed mapping validation and no compiler launch after incomplete preflight.
Run the deduplicated native/artifact/evidence/isolated-command union and existing
path-gate/aggregate/doc contracts under fresh admission and the nonblocking lock.
Fixtures establish parser/contract behavior only; real macOS closure and both
skip-build shards still need the root-owned automatic hosted qualification.

## Checkpoint and limits

This proposal changes no production source, test, workflow, allowlist or remote
head. The current source still rejects the escape before compilation. Prior
05519fd fixture evidence is 154 passing tests plus path-gate/aggregate and doc
contracts; it is not MobileDevice alias-admission or native compatibility proof.
Local Swift and plutil remain unavailable. No tests were repeated for this
path-string verification. The nine known transferred residuals, frozen patches
and daily 05:00 America/New_York schedule remain unchanged. Root alone watches CI.
