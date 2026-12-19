# Provenance: `claude/cli-usage-tall-panel`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: upstream #4391/#4392. Claude's inline renderer draws a heavy account's `/usage` panel at about 100 rows; the PTY and replay screen share a 200-row viewport so `Current session` stays on screen. Partially overwritten headings (`Setti gs`) must still bound the newest usage panel.
- Recording source: real Claude Code 2.1.294 `/usage` PTY capture (200×160) from upstream `steipete/CodexBar` v0.87.0 (`edd7b8be`), `Tests/CodexBarTests/Fixtures/Providers/Claude/usage-pty-2.1.294-tall-panel.ansi`, added in `0ca134822`. Copied byte for byte.
- Sanitization (upstream): the command-palette skill description is blanked to `x`s; skill, plugin, MCP server and time zone names are replaced with synthetic ones of the same length. No account identity is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
