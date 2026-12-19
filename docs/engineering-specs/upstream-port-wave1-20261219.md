# Engineering Spec — Upstream Port Wave 1 (2026-12-19)

<!-- codex-section:begin id="spec.upstream-port-wave1-20261219#ctx.artifact-header.001" -->
Artifact Type: `engineering-spec`

Artifact ID: `spec.upstream-port-wave1-20261219`

Purpose: Port selected upstream CodexBar reliability fixes for the Codex, Claude and Antigravity providers into
the Jones repository as scoped adapt-ports, without a full upstream sync and without regressing Jones-specific
behavior.

Governing artifact: owner request 2026-12-19

Specification owner: coordinator

Integration owner: root coordinator

Consumers: wave-1 lane builders (L1–L7), verifier, delivery owner

Authority effect: none
<!-- codex-section:end id="spec.upstream-port-wave1-20261219#ctx.artifact-header.001" -->

## Baseline and decision

<!-- codex-section:begin id="spec.upstream-port-wave1-20261219#ctx.baseline.001" -->
- Upstream: `steipete/CodexBar`. Merge base with this repository:
  `392310c665485f8d57c93881e7416c5ebf69d8ef`.
- Upstream reference points: stable `v0.87.0` at `edd7b8be`; `main` at `1a9a8cba`.
- Decision: **selective adapt-ports, no full sync.** Each lane reads the cited upstream changes, then
  re-implements the behavior against current Jones code. Upstream code is not merged or cherry-picked wholesale,
  and upstream structure is adopted only where it does not displace the preserved Jones behavior below.
<!-- codex-section:end id="spec.upstream-port-wave1-20261219#ctx.baseline.001" -->

## Lanes

<!-- codex-section:begin id="spec.upstream-port-wave1-20261219#req.lanes.001" -->
Each lane is an independent change limited to its provider area. Upstream PR numbers and commit prefixes
identify the source behavior; where a commit is not listed, the PR is the reference.

| Lane | Scope | Upstream references |
| --- | --- | --- |
| L1 | Codex managed-account preservation | #4962 `197025e12`; #4301 `4b4094042`; #4342 `885d140d9`; #3560 `588ccdca6` |
| L2 | Codex background task ownership and wrapped transport failures | #3775 `8971410f9`; #3667 `68a9005a2` |
| L3 | Codex OAuth read retry, owned bytes, terminal 403 and fresh CLI plan | #4088 `9013fd81b`; #3466 `46b8840b2`; `43f757068` |
| L4 | Codex weekly reset confirmation | #3851 `8c8dfd205`; #4218 `20daa8063`; #4960 `6960834e2` |
| L5 | Claude probe process ownership | #4830 `41cf60fa8`; #5465 `a43d89b0e`; #4544 `959b86809`; #4292 `5df4fb0d8`; #3651 `769f26d50` |
| L6 | Claude CLI panel parsing | #5244 `42fd5a195`; #5278 `3cc742d42`; #5447 `7785cc890`; #3854; #4392 |
| L7 | Antigravity `agy` subprocess and version cache | #5463 `e33483b20`; #4963 `18f74e039`; #4451 `7f1ec1f8a`; #4077 `a8664829e` |

Every lane keeps the repository's provider-isolation, Keychain and test-profile contracts, uses parser tests,
stubs or test stores instead of live probes, and adds focused regression coverage for the ported behavior.
<!-- codex-section:end id="spec.upstream-port-wave1-20261219#req.lanes.001" -->

## Preserved Jones behavior

<!-- codex-section:begin id="spec.upstream-port-wave1-20261219#req.preserved.001" -->
No lane may remove or weaken:

- Fleet and Authfleet account discovery.
- System Account handling and switching.
- Account aliases and usage forecasts.
- Default Codex account deduplication.
- Jones Code session discovery.
- Native Claude profiles and `CLAUDE_CONFIG_DIR` handling.
- Weekly-only quota presentation.
- MCP isolation for Claude probes.
- Typed parsers in place of ad-hoc string handling.
- Per-profile `GEMINI_HOME` for `agy`.

Where an upstream change conflicts with one of these, the lane keeps the Jones behavior and ports only the
compatible part.
<!-- codex-section:end id="spec.upstream-port-wave1-20261219#req.preserved.001" -->

## Deferred and dropped

<!-- codex-section:begin id="spec.upstream-port-wave1-20261219#ctx.deferred.001" -->
Deferred to later waves, each needing its own scope:

- Cost accounting changes (#5455 and related).
- Antigravity model-family quota buckets.
- Claude OAuth recovery policy.
- Keychain behavior changes.
- Wave-3 CPU work, only after measurement establishes the need.

Dropped: the upstream Claude weekly-boundary rule.
<!-- codex-section:end id="spec.upstream-port-wave1-20261219#ctx.deferred.001" -->
