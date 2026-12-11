# Provider payload golden corpus

Sanitized raw provider inputs paired with the exact normalized output of CodexBar's portable
`CodexBarCore` parsers. [`TestsLinux/ProviderPayloadCorpusTests.swift`](../../TestsLinux/ProviderPayloadCorpusTests.swift)
walks every case on macOS and Linux. It verifies each case's `SHA256SUMS` and compares the parser
output byte for byte with `expected.json`.

## Layout

```text
Fixtures/ProviderPayloads/<provider>/<case>/
  input.txt | input.json | settings.json   raw input, exactly as the parser receives it
  case.json                                parser ID and fixed parameters
  expected.json                            canonical normalized output
  PROVENANCE.md                            source, regression class and sanitization
  SHA256SUMS                               `shasum -a 256` listing for every other file
```

`case.json` selects one parser:

| `parser` | Entry point | Parameters |
| --- | --- | --- |
| `claude-cli-usage` | `ClaudeStatusProbe.parse(text:)` | none |
| `claude-oauth-usage` | OAuth usage mapping, then the `ClaudeOAuthFetchStrategy` snapshot projection | optional `rateLimitTier`, `subscriptionType` |
| `codex-cli-status` | `CodexStatusProbe.parse(text:now:)` | `now`, local wall-clock time `yyyy-MM-ddTHH:mm` |
| `jones-code-settings` | `JonesCodeProviderDiscovery.parse(data:settingsURL:home:)` | `home`, `settingsPath` |

A case directory may contain only the files listed in its `SHA256SUMS` plus `SHA256SUMS` itself.
The test fails on a tampered, missing, unlisted or nested file.

## Normalized output

`expected.json` uses sorted keys, two-space indentation, explicit `null`s and Swift's shortest
round-trip rendering for doubles. A thrown parser error is a snapshot too:
`{"error": {"type": ..., "value": ...}}`.

The output omits only values that depend on the host or on the wall clock:

- the captured `rawText` and every `updatedAt`;
- Claude CLI `resetsAt`, which is resolved relative to the current date (the scraped reset text stays);
- Claude OAuth `resetDescription`, which is formatted in the host locale and time zone (the absolute
  `resetsAt` instant stays, in UTC);
- Codex reset instants, which are parsed in the host time zone and therefore render as local
  wall-clock text (`...ResetsAtLocal`) for the fixed `now`.

## Sanitization

Inputs must not contain real account emails, names, organization IDs, tokens, session IDs or home
paths. Use `example.com` addresses, fictitious names and `/fixture/home`. Secret references use
placeholders such as `op://Fixture/...`. Record what was replaced in `PROVENANCE.md`.

## Manual-only regeneration

Expected snapshots change only through a deliberate, reviewed edit. No script, test or CI job
writes to this directory.

1. Change the parser and run
   `./Scripts/test.sh --command swift test --filter ProviderPayloadCorpusTests`.
2. A mismatch prints the new canonical output. Confirm that every changed field is intended.
3. Replace `expected.json` with that output, update `PROVENANCE.md` if the source or reason
   changed, and regenerate the digests from inside the case directory:

   ```bash
   shasum -a 256 $(ls | grep -vx SHA256SUMS) > SHA256SUMS
   ```

4. Explain each changed snapshot in the pull request.

To add a case, create the directory with the files above, write `expected.json` by hand from the
intended behavior, and let the test confirm it before generating `SHA256SUMS`.
