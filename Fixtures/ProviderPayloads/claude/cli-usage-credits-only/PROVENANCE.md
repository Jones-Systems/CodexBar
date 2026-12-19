# Provenance: `claude/cli-usage-credits-only`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: upstream #5166/#5278 (`3cc742d42`). A credits-only panel has a `Usage credits` spent/limit line and no quota bars; it is a valid parse with every quota absent. Usage-insight shares (`80% Start fresh…`) are never read as quota. The spend amounts are not part of the normalized snapshot; `ClaudeCLIUsagePanelTests` asserts them and the spend-limit projection.
- Recording source: the credits-only panel text from upstream `Tests/CodexBarTests/ClaudeCLISpendCapTests.swift` at upstream `steipete/CodexBar` v0.87.0 (`edd7b8be`), with SGR styling added. No live provider capture was made.
- Sanitization: synthetic amounts; no account identity is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
