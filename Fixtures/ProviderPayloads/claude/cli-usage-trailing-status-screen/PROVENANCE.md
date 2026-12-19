# Provenance: `claude/cli-usage-trailing-status-screen`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: Jones adaptation of upstream #5278 (`3cc742d42`). In a reused session the capture ends with a `/status` screen under the same Settings navigation header. The newest usage panel stays authoritative, and the status context meter (`0% context`) is never read as quota. Identity comes from the whole capture.
- Recording source: hand-written Jones fixture in the SGR-styled shape of the existing `cli-usage-weekly-only` case. No live provider capture was made.
- Sanitization: `fixture@example.com` and `Example Org` are fictitious.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
