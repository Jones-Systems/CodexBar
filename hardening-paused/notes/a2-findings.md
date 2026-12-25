# A2 findings (effort=xhigh)

## A2-1 (high on Linux, Jones+upstream mix) DateFormatter traps on a zone CoreFoundation has no file for
- Sources/CodexBarCore/Providers/Claude/ClaudeStatusProbe.swift:1227 (zone from CLI text) -> :1245 `formatter.timeZone = timeZone` -> :1258 `formatter.date(from:)` traps in libFoundation `DateFormatter.State._setFormatterAttributes`.
- Trigger: Claude prints `Resets 11:30pm (Asia/Calcutta)`; machine w/o tzdata-legacy (stock Ubuntu 24.04). `TimeZone(identifier:)` is ICU and accepts it.
- Proof: (1) CLIOutputParserPropertyTests in swiftbox-nolegacytz: "Program crashed: Illegal instruction", frame ClaudeStatusProbe.parseDate:1258. (2) end to end: fake `claude` + `CodexBarCLI usage --provider claude --source cli` in nolegacytz: Asia/Kolkata rc=0 with right figures; Asia/Calcutta "Signal 4 ... Program crashed".
- Scratch map (n2/tz1): traps for Asia/Calcutta, Europe/Kiev, US/Pacific, America/Buenos_Aires, Africa/Asmera, Asia/Katmandu; fine for Asia/Kolkata, EST5EDT, EST, PST, GMT, UTC, GMT+2, JST. nil (falls to .current): PDT, "+05:30", Z.
- Same hazard for `formatter.timeZone = .current` when TZ env names a zone with no file: TZ=US/Pacific on stock Ubuntu; TZ=America/New_York in image with no /usr/share/zoneinfo (slim containers, static musl CLI). A formatter whose timeZone is left unset does not trap (falls to UTC, like glibc). Calendar never traps. ISO8601DateFormatter.timeZone = legacy zone also traps.
- Fix idea: parse the reset text in GMT with a GMT calendar, take wall-clock fields only, then resolve with the target-zone Calendar as today. The formatter never sees outside zone. ~10 lines.

## Notes / minor
- docs/antigravity.md says "for each model group"; code shows Gemini only since dccdfeaaf. Stale doc, low.
- AntigravityProviderRuntime.providerDidFail (AntigravityProviderImplementation.swift:104) drops the shown quota on the first failed refresh, bypassing the failure gate other providers get. Design choice in e1e1ae7ca, untested/undocumented. Owner decision, low.

## Ruled out so far
- AntigravityQuota.parse: agy prints remaining_fraction 0 explicitly (recorded fixture); epoch reset handled; bad entries isolated.
- JonesCodeProviderDiscovery.orderedInstanceIDs: escape/unterminated string bounds OK on read.

## A2-1b (medium, Linux CLI) the same trap from the machine's own TZ
- TZ names a zone with no zoneinfo file (TZ=US/Pacific on stock Ubuntu 24.04; TZ=America/New_York in a slim container with no tzdata).
- Proven crashing (stock Ubuntu 24.04, TZ=US/Pacific, synthetic logs): `cost --provider claude` rc=132 at CostUsageModels.swift:1242; `cost --provider both --format json` rc=132 same line; `cards --brief` rc=132 at CLICardsBriefRenderer.swift:584 (zone set at :582). `usage`, `cards`, `sessions` rc=0.
- Sites: CostUsageModels.swift:1305, CLICardsBriefRenderer.swift:582, CLICostCommand.swift:260, CodexStatusProbe.swift:199.
