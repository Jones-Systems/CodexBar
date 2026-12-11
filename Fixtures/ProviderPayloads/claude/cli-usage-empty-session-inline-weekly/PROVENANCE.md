# Provenance: `claude/cli-usage-empty-session-inline-weekly`

- Parser: `ClaudeStatusProbe.parse(text:)` (`claude-cli-usage`)
- Regression class: #61 with #56 (an empty, truncated session heading followed by an inline weekly row must leave the session absent instead of borrowing the weekly `69% used` and its `resetsDec 8` reset).
- Recording source: the portable #61 regression capture in `TestsLinux/PlatformGatingTests.swift`.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: no account identity, email, organization, path or token is present.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
