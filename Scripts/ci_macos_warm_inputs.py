#!/usr/bin/env python3
"""Bounded, read-only observations before a manual macOS producer build."""

import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import time


SAMPLES = (
    "Sources/CodexBar/AdaptiveRefreshPolicy.swift",
    "Tests/CodexBarTests/AdaptiveRefreshPolicyTests.swift",
)
DEPENDENCY = ".build/checkouts/swift-log"
MODULE_CACHE = ".build/arm64-apple-macosx/debug/ModuleCache"
MAX_SAMPLE_BYTES = 1024 * 1024
STEP_OUTCOMES = {value: value for value in ("success", "failure", "cancelled", "skipped")}
STEP_OUTCOMES[""] = "missing"


def readback(values, raw):
    return values.get(raw, "malformed")


def inspect_path(root, relative, kind):
    path = root / relative
    receipt = {"relative": relative, "canonical": str(path), "status": "present"}
    current = root
    for part in Path(relative).parts:
        current /= part
        try:
            info = current.lstat()
        except FileNotFoundError:
            return receipt | {"status": "absent"}
        except OSError:
            return receipt | {"status": "unavailable"}
        expected = kind if current == path else stat.S_ISDIR
        if not expected(info.st_mode):
            return receipt | {"status": "malformed", "canonical": None}
    return receipt


def sample(root, relative):
    receipt = inspect_path(root, relative, stat.S_ISREG)
    if receipt["status"] != "present":
        return receipt
    try:
        descriptor = os.open(root / relative, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(descriptor, "rb") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode):
                return receipt | {"status": "malformed", "canonical": None}
            data = stream.read(MAX_SAMPLE_BYTES + 1)
            after = os.fstat(stream.fileno())
    except OSError:
        return receipt | {"status": "unavailable"}
    if len(data) > MAX_SAMPLE_BYTES:
        return receipt | {"status": "too-large"}
    if len(data) != info.st_size or (after.st_size, after.st_mtime_ns) != (info.st_size, info.st_mtime_ns):
        return receipt | {"status": "changed-during-read"}
    return receipt | {"mtime_ns": info.st_mtime_ns, "sha256": hashlib.sha256(data).hexdigest()}


def capture(command, cwd):
    try:
        result = subprocess.run(command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                check=True, timeout=5, text=True)
    except (OSError, subprocess.SubprocessError, UnicodeError):
        return ""
    return result.stdout.strip() if len(result.stdout) <= 4096 else ""


def token(raw, pattern):
    return raw if re.fullmatch(pattern, raw) else None


def dependency(root):
    receipt = inspect_path(root, DEPENDENCY, stat.S_ISDIR)
    if receipt["status"] != "present":
        return receipt
    git_dir = inspect_path(root, f"{DEPENDENCY}/.git", stat.S_ISDIR)
    revision = None
    if git_dir["status"] == "present":
        raw = capture(["git", "--no-optional-locks", "--git-dir=.git", "rev-parse", "--verify", "HEAD"],
                      root / DEPENDENCY)
        revision = token(raw, r"[0-9a-f]{40}")
    return receipt | {"revision": revision, "revision_status": "observed" if revision else "unavailable",
                      "manifest_sample": sample(root, f"{DEPENDENCY}/Package.swift")}


def xcode_path(raw):
    if not re.fullmatch(r"/Applications/Xcode_26\.[23]\.app/Contents/Developer/[a-zA-Z0-9/_.+-]+", raw):
        return None
    path = Path(raw)
    if ".." in path.parts or str(path) != raw:
        return None
    try:
        return str(path.resolve(strict=True))
    except (OSError, RuntimeError):
        return None


def collect(root, environment, tool_reader=capture):
    started = time.monotonic()
    root = root.resolve(strict=True)
    mode = readback({"seed": "seed", "warm": "warm", "cold": "cold"}, environment.get("CACHE_MODE", ""))
    outcome = readback(STEP_OUTCOMES, environment.get("CACHE_OUTCOME", ""))
    match = readback({"": "miss-or-unset", "true": "exact", "false": "non-exact"}, environment.get("CACHE_HIT", ""))
    if mode == "cold" and outcome == "skipped" and match == "miss-or-unset":
        match = "bypassed"
    return {
        "schema": "codexbar.macos-warm-inputs/v1",
        "mode": mode,
        "cache_outcome": outcome,
        "cache_match": match,
        "source_revision": token(environment.get("GITHUB_SHA", ""), r"[0-9a-f]{40}"),
        "runner_image_version": token(environment.get("ImageVersion", ""), r"[0-9.]{1,40}"),
        "toolchain_id": token(environment.get("TOOLCHAIN_ID", ""), r"[0-9a-f]{64}"),
        "sdk_version": token(tool_reader(["/usr/bin/xcrun", "--no-cache", "--sdk", "macosx",
                                          "--show-sdk-version"], root), r"[0-9.]{1,20}"),
        "sdk_build": token(tool_reader(["/usr/bin/xcrun", "--no-cache", "--sdk", "macosx",
                                        "--show-sdk-build-version"], root), r"[0-9A-Z]{1,20}"),
        "sdk_path": xcode_path(tool_reader(["/usr/bin/xcrun", "--no-cache", "--sdk", "macosx",
                                           "--show-sdk-path"], root)),
        "swift_path": xcode_path(tool_reader(["/usr/bin/xcrun", "--no-cache", "--find", "swift"], root)),
        "build": inspect_path(root, ".build", stat.S_ISDIR),
        "default_debug_module_cache": inspect_path(root, MODULE_CACHE, stat.S_ISDIR),
        "module_cache_override_present": any(environment.get(name) for name in
                                             ("SWIFTPM_MODULECACHE_OVERRIDE", "SWIFTPM_TESTS_MODULECACHE")),
        "samples": [sample(root, relative) for relative in SAMPLES],
        "dependency": dependency(root),
        "driver_decisions": "not-collected",
        "elapsed_seconds": round(time.monotonic() - started, 3),
    }


if __name__ == "__main__":
    print(json.dumps(collect(Path.cwd(), os.environ), sort_keys=True))
