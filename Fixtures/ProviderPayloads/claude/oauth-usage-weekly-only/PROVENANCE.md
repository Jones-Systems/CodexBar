# Provenance: `claude/oauth-usage-weekly-only`

- Parser: `ClaudeUsageFetcher` OAuth mapping plus `ClaudeOAuthFetchStrategy` snapshot projection (`claude-oauth-usage`)
- Regression class: #56 (with `five_hour: null` the weekly window becomes the primary fallback; the projected snapshot must drop that duplicate instead of showing the weekly lane twice).
- Recording source: the `GET /api/oauth/usage` response shape (microsecond `resets_at`, null windows, disabled `extra_usage`) used by `Tests/CodexBarTests/ClaudeWebUsageExtraWindowTests.swift` and `ClaudeWeeklyOnlyUsageTests.swift`.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: no token, account or organization field is present; reset instants are fixed values.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
