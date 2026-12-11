# Provenance: `claude/cli-usage-full-panel-identity`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: baseline for #56/#61 (a complete panel keeps session, weekly and model-scoped rows on their own resets; the `Extra usage` section adds no window; identity lines resolve the Max plan).
- Recording source: the full `/usage` panel and ANSI-wrapped identity samples in `Tests/CodexBarTests/StatusProbeTests.swift`, joined as one capture.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: identity replaced with `fixture-user@example.com` and `Example Fixture Org`.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
