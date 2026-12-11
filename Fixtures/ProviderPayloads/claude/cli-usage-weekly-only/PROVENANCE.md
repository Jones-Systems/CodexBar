# Provenance: `claude/cli-usage-weekly-only`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: #56 (weekly-only accounts render no `Current session` panel; the weekly percentage must not be stolen as a session limit and the scoped model row stays a separate window).
- Recording source: weekly-only `/usage` capture shape from `Tests/CodexBarTests/ClaudeWeeklyOnlyUsageTests.swift`, with the SGR styling a real PTY capture carries re-added.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: session ID replaced with the nil-variant UUID `00000000-0000-4000-8000-000000000000`; no account identity is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
