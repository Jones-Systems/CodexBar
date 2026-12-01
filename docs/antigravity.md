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
