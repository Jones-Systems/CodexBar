# Provenance: `codex/cli-status-boxed-panel`

- Parser: `CodexStatusProbe.parse(text:now:)` (`codex-cli-status`)
- Regression class: boundary for CLI layout drift (the bordered `/status` card, context-window row and thousands-separated credits).
- Recording source: the bordered Codex CLI `/status` card layout, with the rows asserted by `Tests/CodexBarTests/StatusProbeTests.swift`.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: account replaced with `fixture-user@example.com`; directory replaced with `~/fixture/project`.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).

## Pinned known defect

This snapshot characterizes current behavior, including a latent defect found while recording the
corpus: `TextParsing.resetString(fromLine:)` keeps everything after `resets`, so the card's padding
and right border (`│`) stay in both reset descriptions, and `CodexStatusProbe.parseResetDate` then
cannot resolve either reset instant (`...ResetsAtLocal` is `null`). Percentages and credits are
unaffected. `/status` scraping is a diagnostics path (see `docs/codex.md`). A parser fix must update
this snapshot deliberately.
