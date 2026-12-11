# Provenance: `codex/cli-status-update-prompt`

- Parser: `CodexStatusProbe.parse(text:now:)` (`codex-cli-status`)
- Regression class: boundary (an update prompt blocks `/status`; it must surface as `updateRequired`, not as a generic parse failure or partial quota).
- Recording source: the Codex CLI startup update prompt layout.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: version numbers are fictitious; no account identity is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
