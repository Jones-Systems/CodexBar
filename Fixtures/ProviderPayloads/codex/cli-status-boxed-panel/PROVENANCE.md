# Provenance: `codex/cli-status-boxed-panel`

- Parser: `CodexStatusProbe.parse(text:now:)` (`codex-cli-status`)
- Regression class: boundary for CLI layout drift (the bordered `/status` card, context-window row and thousands-separated credits).
- Recording source: the bordered Codex CLI `/status` card layout, with the rows asserted by `Tests/CodexBarTests/StatusProbeTests.swift`.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: account replaced with `fixture-user@example.com`; directory replaced with `~/fixture/project`.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).

## Snapshot history

- `833c7eb04` (#70) pinned a latent defect found while recording the corpus:
  `TextParsing.resetString(fromLine:)` kept everything after `resets`, so the card's padding and right
  border (`│`) stayed in both reset descriptions (`"14:05)            │"`,
  `"09:30 on 15 Dec)  │"`), and `CodexStatusProbe.parseResetDate` could not resolve either reset
  instant (both `...ResetsAtLocal` were `null`).
- `work/r3-cb-parser-fix-and-props` fixed the defect: `resetString(fromLine:)` now cuts the tail at the
  first box-drawing character and trims the padding, as `TextParsing.textBeforeBoxBorder(_:)`. The
  descriptions changed to `"14:05)"` and `"09:30 on 15 Dec)"`, identical to the unbordered rows, and the
  instants now resolve for the fixed `now` (`2026-12-11T12:00`): `fiveHourResetsAtLocal`
  `2026-12-11T14:05:00` and `weeklyResetsAtLocal` `2026-12-15T09:30:00`. Percentages, credits and
  the monthly credit limit are unchanged. `/status` scraping is a diagnostics path (see `docs/codex.md`).
