# Provenance: `claude/cli-usage-differential-redraw`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: upstream #3746/#3854. A differential redraw writes `us`, jumps over the previous frame's `e`, then writes `d`; stripping escapes yields `51%usd` and loses the scoped Fable quota and reset spacing.
- Recording source: synthetic fixture from upstream `steipete/CodexBar` v0.87.0 (`edd7b8be`), `Tests/CodexBarTests/Fixtures/Providers/Claude/usage-pty-differential-redraw.ansi` (layout of upstream #3822). Copied byte for byte.
- Sanitization (upstream): workspace and tool names are synthetic; quotas and reset labels are fixed test data. No account identity is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
