# Provenance: `codex/cli-status-data-not-available`

- Parser: `CodexStatusProbe.parse(text:now:)` (`codex-cli-status`)
- Regression class: malformed/boundary (a fresh session renders limit rows without values; the parse must be rejected for retry rather than publishing empty quota).
- Recording source: the bordered Codex CLI `/status` card before its first rate-limit event.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: no account identity, path or token is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
