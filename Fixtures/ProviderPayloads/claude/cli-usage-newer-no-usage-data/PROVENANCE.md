# Provenance: `claude/cli-usage-newer-no-usage-data`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: Jones adaptation of upstream #5278 (`3cc742d42`), stale panel rejection. A newer `No usage data` panel followed by a `/status` screen must fail; the older quota frame must not stand in for it, as the former whole-capture fallback allowed.
- Recording source: hand-written Jones fixture. No live provider capture was made.
- Sanitization: no account identity is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
