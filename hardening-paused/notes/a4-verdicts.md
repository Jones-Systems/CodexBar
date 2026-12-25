# A4 verdicts on A9 findings (base fd0f4d69d)
## A9-13 so far: CONFIRMED (fix being judged)
- logs run 51736440082: linux job 159938816782 has 0 CLIEntryTests mentions (310 tests); shards 159952044250/302 both print "Skipping macOS CI-only suites".
- CodexBarTests was macOS-only already in 53db57a3d (2026-05-11), so the comment "Linux CI still runs it" was false when written. work-notes call the exclusion deliberate, but only because of the hang (used-feature-test-measurements.md:71). Runner now macos-26-arm64, not Intel.
- TestsLinux target also runs on macOS shards (CodexBarLinuxTests.* in selection), so a move also brings it back on macOS under another name.
- PR #141 does not touch filtered_suites_for_environment or CLIEntry.
- Linux copy: 34/34 pass in 0.79 s with (a) executable path = Bundle.main.bundleURL + name (the macOS helper's deletingLastPathComponent is one level off on Linux: 9 failures) and (b) /bin/bash. With /bin/sh one test fails: dash has no `exec -a` ("exec: -a: not found"). So A9's "/bin/sh" is wrong; use /bin/bash. Working copy: n4/clientry/.
- Fix verdict: move to TestsLinux works, no edit of #141 files. Move also runs on macOS shards as CodexBarLinuxTests.CLIEntryTests (skip list matches CodexBarTests.* only) -> small risk the old hang returns there.
## A9-1 so far
- no pin tests on lint-linux text; #1646 (5e38f6beb) only says "keep app locale checks on macOS"/"split platform-specific"; no reason given for SwiftFormat.
- RISK: A9's own full Linux run ended "error: wrap rule timed out" / "enumNamespaces rule timed out" (n9/fmt.log) -> would be a red lint job. Rerunning.
