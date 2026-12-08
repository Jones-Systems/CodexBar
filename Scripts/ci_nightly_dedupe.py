#!/usr/bin/env python3
"""Report whether this scheduled CI run repeats an already-successful nightly.

A scheduled run on an unchanged default-branch SHA re-ran the full macOS and Linux
suites every night. When an earlier scheduled run of this workflow already succeeded
for the exact same SHA, write `duplicate=true` so the platform jobs are skipped.
Any lookup failure or ambiguity writes `duplicate=false` and the nightly runs in full.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys


def prior_success(runs: list[dict], sha: str, run_id: str) -> dict | None:
    for run in runs:
        if (str(run.get("id")) != run_id and run.get("head_sha") == sha and run.get("event") == "schedule"
                and run.get("status") == "completed" and run.get("conclusion") == "success"):
            return run
    return None


def fetch_runs(repository: str, workflow_ref: str, sha: str) -> list[dict]:
    # github.workflow_ref is "<owner>/<repo>/.github/workflows/<file>@<ref>".
    match = re.fullmatch(r"[^/]+/[^/]+/\.github/workflows/([^/@]+)@.+", workflow_ref)
    if match is None:
        raise ValueError("unrecognized GITHUB_WORKFLOW_REF")
    path = (f"repos/{repository}/actions/workflows/{match.group(1)}/runs"
            f"?event=schedule&status=success&head_sha={sha}&per_page=20")
    output = subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True, timeout=60).stdout
    return json.loads(output).get("workflow_runs", [])


def main() -> int:
    environment = os.environ
    sha = environment.get("GITHUB_SHA", "")
    duplicate, reason = False, "no earlier successful nightly for this SHA"
    try:
        if environment.get("GITHUB_EVENT_NAME") != "schedule" or not re.fullmatch(r"[0-9a-f]{40}", sha):
            raise ValueError("not a scheduled run on an exact SHA")
        run = prior_success(fetch_runs(environment["GITHUB_REPOSITORY"], environment["GITHUB_WORKFLOW_REF"], sha),
                            sha, environment.get("GITHUB_RUN_ID", ""))
        if run is not None:
            duplicate = True
            reason = f"unchanged nightly: run {run['id']} already passed {sha[:12]}"
    except (OSError, KeyError, ValueError, subprocess.SubprocessError, json.JSONDecodeError) as error:
        reason = f"nightly lookup unavailable ({type(error).__name__}); running in full"
    print(f"duplicate={str(duplicate).lower()} reason={reason}", flush=True)
    output = environment.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(f"duplicate={str(duplicate).lower()}\nreason={reason}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
