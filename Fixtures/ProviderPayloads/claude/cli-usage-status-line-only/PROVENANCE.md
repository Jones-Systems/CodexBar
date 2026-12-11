# Provenance: `claude/cli-usage-status-line-only`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: malformed capture (the usage panel never rendered; the status-line `0%` context meter must not be accepted as a quota, so the parse is rejected).
- Recording source: the status-line prefix of a Claude Code 2.1.x PTY capture with the panel body cut off.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: no account identity, email, organization, path or token is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
