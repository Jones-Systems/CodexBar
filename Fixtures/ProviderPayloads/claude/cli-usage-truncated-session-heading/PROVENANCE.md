# Provenance: `claude/cli-usage-truncated-session-heading`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: #61 (a PTY redraw truncates `Current session` to `Curretsession`; the session percentage and its compact `resetsin 4h` reset must still be recovered, and the status-line `0%` context meter must not be read as quota).
- Recording source: layout of a Claude Code 2.1.x `/usage` PTY capture mid-redraw, reconstructed from the #61 regression samples in `Tests/CodexBarTests/StatusProbeTests.swift`.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: no account identity, email, organization, path or token is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
