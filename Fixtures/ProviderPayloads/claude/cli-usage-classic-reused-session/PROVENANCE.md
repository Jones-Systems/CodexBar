# Provenance: `claude/cli-usage-classic-reused-session`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: upstream #5143/#5244 (classic renderer) with #3854 frame replay. The second `/usage` of a reused session redraws only changed cells (`46%` becomes `47%`, `2pm` becomes `1:59pm`); stripping escapes instead of replaying them keeps the stale weekly value. Weekly-only account (#56): no `Current session` row may be invented.
- Recording source: real Claude Code 2.1.332 `/usage` PTY capture (200×160, `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1`) from upstream `steipete/CodexBar` v0.87.0 (`edd7b8be`), `Tests/CodexBarTests/Fixtures/Providers/Claude/usage-pty-2.1.332-classic-reused-session.ansi`, added in `42fd5a195`. Copied byte for byte.
- Sanitization (upstream): skill, subagent and MCP server names replaced with synthetic names of the same length. No account email, organization, token or home path is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
