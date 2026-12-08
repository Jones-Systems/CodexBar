#!/usr/bin/env python3
"""Report whether this scheduled CI run repeats an already-verified run of the same SHA.

A scheduled run on an unchanged default-branch SHA re-ran the full macOS and Linux
suites every night, including SHAs that their own `main` push run had just verified.
Write `duplicate=true` when an earlier run of this workflow succeeded for the exact SHA
and covered every platform: an earlier successful nightly (nightlies select every
platform), or a `main` push run whose macOS route and every Linux job ran and succeeded.
A path-gated push that skipped a platform does not count. Any lookup failure or
ambiguity writes `duplicate=false` and the nightly runs in full.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from collections.abc import Callable

LINUX_JOBS = 3  # build-linux-musl-cli plus the two build-linux-cli architectures.


def macos_route_succeeded(jobs: list[tuple[str, str]]) -> bool:
    """Exactly one macOS route ran and passed: the single runner, or the producer plus shards."""
    single = [conclusion for name, conclusion in jobs if name == "swift-macos"]
    split = [(name, conclusion) for name, conclusion in jobs
             if name == "swift-build-macos" or name.startswith("swift-test-macos")]
    shards = [conclusion for name, conclusion in split if name.startswith("swift-test-macos")]
    single_route = single == ["success"] and all(conclusion == "skipped" for _, conclusion in split)
    split_route = (("swift-build-macos", "success") in split and shards and set(shards) == {"success"}
                   and all(conclusion == "skipped" for conclusion in single))
    return bool(single_route) != bool(split_route)


def full_platform_coverage(jobs: list[dict]) -> bool:
    pairs = [(str(job.get("name", "")), str(job.get("conclusion", ""))) for job in jobs]
    linux = [conclusion for name, conclusion in pairs if name.startswith("build-linux")]
    return len(linux) >= LINUX_JOBS and set(linux) == {"success"} and macos_route_succeeded(pairs)


def prior_success(runs: list[dict], sha: str, run_id: str,
                  jobs_for: Callable[[dict], list[dict]]) -> dict | None:
    for run in runs:
        if (str(run.get("id")) == run_id or run.get("head_sha") != sha or run.get("status") != "completed"
                or run.get("conclusion") != "success"):
            continue
        if run.get("event") == "schedule":
            return run
        if run.get("event") == "push" and full_platform_coverage(jobs_for(run)):
            return run
    return None


def gh_json(path: str) -> dict:
    output = subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True, timeout=60).stdout
    return json.loads(output)


def fetch_runs(repository: str, workflow_ref: str, sha: str) -> list[dict]:
    # github.workflow_ref is "<owner>/<repo>/.github/workflows/<file>@<ref>".
    match = re.fullmatch(r"[^/]+/[^/]+/\.github/workflows/([^/@]+)@.+", workflow_ref)
    if match is None:
        raise ValueError("unrecognized GITHUB_WORKFLOW_REF")
    path = (f"repos/{repository}/actions/workflows/{match.group(1)}/runs"
            f"?branch=main&status=success&head_sha={sha}&per_page=20")
    return gh_json(path).get("workflow_runs", [])


def main() -> int:
    environment = os.environ
    sha = environment.get("GITHUB_SHA", "")
    duplicate, reason = False, "no earlier full-coverage success for this SHA"
    try:
        if environment.get("GITHUB_EVENT_NAME") != "schedule" or not re.fullmatch(r"[0-9a-f]{40}", sha):
            raise ValueError("not a scheduled run on an exact SHA")
        repository = environment["GITHUB_REPOSITORY"]
        run = prior_success(
            fetch_runs(repository, environment["GITHUB_WORKFLOW_REF"], sha), sha, environment.get("GITHUB_RUN_ID", ""),
            lambda candidate: gh_json(f"repos/{repository}/actions/runs/{candidate['id']}/jobs?per_page=100")["jobs"])
        if run is not None:
            duplicate = True
            reason = f"unchanged nightly: {run['event']} run {run['id']} already passed {sha[:12]} on every platform"
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError, json.JSONDecodeError) as error:
        duplicate, reason = False, f"nightly lookup unavailable ({type(error).__name__}); running in full"
    print(f"duplicate={str(duplicate).lower()} reason={reason}", flush=True)
    output = environment.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(f"duplicate={str(duplicate).lower()}\nreason={reason}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
