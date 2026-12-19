# Provenance: `claude/cli-usage-window-progress`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: upstream #5447 (`7785cc890`). Claude Code 2.1.341 appends window progress (`· 1h 15m of 5h`, `· day 2 of 7`) to reset rows. The descriptions stay exact; reset-date parsing ignores the suffix (covered by `ClaudeResetWindowProgressSuffixTests`).
- Recording source: synthetic fixture from upstream `steipete/CodexBar` v0.87.0 (`edd7b8be`), `Tests/CodexBarTests/Fixtures/Providers/Claude/usage-pty-2.1.341-window-progress.ansi`. Copied byte for byte.
- Sanitization: synthetic percentages; no account data.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
