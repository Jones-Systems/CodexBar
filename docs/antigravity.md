---
summary: "Track Google AI quota from the official Antigravity CLI."
---

# Antigravity in CodexBar Jones

CodexBar shows the limits and reset times reported by the official Antigravity
CLI for the Google account signed in on this Mac.

1. Install the official [Antigravity CLI](https://antigravity.google/docs/getting-started?tab=cli)
   (version 1.1.11 or later).
2. Run `agy` and sign in with the Google account that holds your Google AI subscription.
3. In CodexBar, open **Settings → Providers → Antigravity**, enable the provider,
   and refresh. CodexBar recognizes common install locations and the
   `ANTIGRAVITY_CLI_PATH` environment override for an absolute executable path.

Refresh uses Google's read-only `agy -p /usage --output-format json` command.
It does not start a conversation or spend model quota. CodexBar shows the
percentage limits and available reset times for each model group reported by
the command. Use Antigravity's own `/usage` view for limits expressed as
absolute amounts. The account and plan are managed in Antigravity.

Available limits depend on your [Google AI plan](https://antigravity.google/docs/plans).
See the [Antigravity CLI changelog](https://antigravity.google/docs/changelog#v1111)
for the read-only command.

## Refresh behavior

CodexBar asks `agy --version` once per executable and reuses the answer while the
resolved executable's path, size, modification time and file identity are unchanged,
so a routine refresh starts one CLI process. Installing, updating or replacing
`agy` at the same path triggers a new version check. Only versions are remembered;
unknown versions, failures and cancelled checks are retried on the next refresh.
Version 1.5.22 and later use `agy usage --json`; 1.1.11 through 1.5.21 use the
read-only `-p /usage` command. A failed `usage --json` is never retried as a prompt.

Each CLI run is passive. It has no terminal input, a 12-second limit and a 256 KiB
output limit. It runs in a private temporary directory that holds failing `open`
and `xdg-open` launchers. That directory comes first on `PATH`, and `BROWSER`
names its failing launcher, so a signed-out CLI cannot open browser sign-in during a
refresh. Run `agy` in Terminal to sign in again. `agy` leads its own process group.
After the CLI exits, times out or is cancelled, CodexBar stops your processes that
remain in that exact group and started after the launch. It checks group membership,
owner and process start identity again before each signal. It never targets
CodexBar's own group or selects processes by name, executable or directory. A helper
that moves to a new process group or session is outside this boundary and is left
alone. The private directory is removed after that cleanup.

The Jones Code profile environment (`GEMINI_HOME`, the selected executable and
removed ambient credentials) passes through unchanged. Changing the selected
profile cancels a refresh that is still running. Errors distinguish a missing CLI,
an outdated or unrecognized CLI version, a signed-out CLI, a timeout, a failed
command and an unrecognized quota response, using fixed messages that never repeat
raw CLI output.
