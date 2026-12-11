# Provenance: `jones-code/settings-order-labels-disabled`

- Parser: `JonesCodeProviderDiscovery.parse(data:settingsURL:home:)` (`jones-code-settings`)
- Regression class: #57 (built-in instances first, then file order rather than dictionary order; provider words stripped from labels; denied and config-disabled rows hidden while still marking Jones Code as the roster authority; fleet wrapper binaries never become the native Claude CLI; secret-reference homes ignored).
- Recording source: the `providerInstances` shape of Jones Code `~/.t3/userdata/settings.json`, as exercised by `TestsLinux/JonesCodeProviderDiscoveryTests.swift`.
- Source commit: `110062689` (`main`, after #68). No live provider capture was made for this corpus.
- Sanitization: account names replaced with fictitious names (Alex, Blair, Casey, Drew, Ellis, Finley); home fixed at `/fixture/home`; the secret reference is the placeholder `op://Fixture/codex-home`.
- Regeneration: manual only, under the [corpus rules](../../README.md#manual-only-regeneration).
