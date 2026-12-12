#!/usr/bin/env python3
"""Record and replay content-verified source mtimes for the cached macOS producer build.

A fresh checkout gives every tracked file a new mtime, so the Swift driver treats the
restored `.build` as stale and recompiles nearly every file. After a successful build,
`record` stores the SHA-256, size and mtime of each tracked regular file inside `.build`.
Before the next build, `restore` reapplies a recorded mtime only when the file at the same
path is byte-identical and the build binding (architecture, toolchain, SDK, package
manifests, profile, build command and workspace path) is unchanged. Edited, new, renamed
or deleted files keep their checkout mtime and rebuild through the normal incremental
dependency graph. Any binding drift or malformed record applies nothing.

See docs/ci-test-build-handoff.md#incremental-producer-builds.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import stat
import subprocess
import sys
import time

SCHEMA = "codexbar.macos-input-mtimes/v1"
MANIFEST = Path(".build") / "codexbar-input-mtimes.json"
CHECKOUTS = Path(".build") / "checkouts"
# Bump when the producer's compiler command or flags change; the Swift driver's own
# build record also rejects changed frontend arguments.
BUILD_COMMAND = "swift build --build-tests --disable-index-store"
MAX_FILES = 50_000
MAX_MANIFEST_BYTES = 64 * 1024 * 1024


def _sha256_file(path: Path) -> tuple[str, int] | None:
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return None
    digest = hashlib.sha256()
    with os.fdopen(descriptor, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode):
            return None
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest(), info.st_size


def dependency_files(root: Path) -> list[str]:
    """Resolved package sources under .build/checkouts (pinned by Package.resolved in the binding).

    They travel inside the cached .build, but an archiver that drops sub-second mtimes would
    otherwise make every dependency module look edited.
    """
    checkouts = root / CHECKOUTS
    if checkouts.is_symlink() or not checkouts.is_dir():
        return []
    paths = []
    for directory, subdirectories, files in os.walk(checkouts):
        subdirectories[:] = sorted(name for name in subdirectories
                                   if name != ".git" and not os.path.islink(os.path.join(directory, name)))
        relative = Path(directory).relative_to(root)
        paths.extend(str(relative / name) for name in files)
    return paths


def tracked_files(root: Path) -> list[str]:
    output = subprocess.run(["git", "-C", str(root), "ls-files", "-z", "--cached"],
                            check=True, capture_output=True).stdout
    paths = {item.decode("utf-8", "surrogateescape") for item in output.split(b"\0") if item}
    paths = sorted(paths | set(dependency_files(root)))
    if len(paths) > MAX_FILES:
        raise ValueError(f"tracked file count {len(paths)} exceeds {MAX_FILES}")
    return paths


def _command_text(command: list[str]) -> str:
    try:
        return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def binding(root: Path, environment: dict[str, str], runner=_command_text) -> dict[str, str]:
    """Inputs that must match exactly before any recorded mtime is replayed."""
    sys.path.insert(0, str(root / "Scripts"))
    import test_profiles

    def file_digest(name: str) -> str:
        path = root / name
        return hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else "absent"

    return {
        "architecture": platform.machine(),
        "toolchain_id": environment.get("CODEXBAR_TEST_TOOLCHAIN_ID", ""),
        "developer_dir": environment.get("DEVELOPER_DIR", ""),
        "sdk": " ".join((runner(["xcrun", "--sdk", "macosx", "--show-sdk-version"]),
                         runner(["xcrun", "--sdk", "macosx", "--show-sdk-build-version"]))),
        "swift": runner(["swift", "--version"]),
        "package_swift_sha256": file_digest("Package.swift"),
        "package_resolved_sha256": file_digest("Package.resolved"),
        "test_profile": test_profiles.selected_profile(environment),
        "test_profile_manifest_sha256": test_profiles.manifest_digest(root),
        "build_command": BUILD_COMMAND,
        "workspace": str(root),
    }


def record(root: Path, environment: dict[str, str], runner=_command_text) -> dict:
    build = root / ".build"
    if build.is_symlink() or not build.is_dir():
        raise ValueError(".build must be an existing directory after a successful build")
    entries = []
    for relative in tracked_files(root):
        path = root / relative
        try:
            info = path.lstat()
        except FileNotFoundError:
            continue
        if not stat.S_ISREG(info.st_mode):
            continue
        hashed = _sha256_file(path)
        if hashed is None:
            continue
        after = path.lstat()
        if (after.st_mtime_ns, after.st_size) != (info.st_mtime_ns, info.st_size) or hashed[1] != info.st_size:
            raise ValueError(f"tracked file changed while recording: {relative}")
        entries.append([relative, hashed[0], info.st_size, info.st_mtime_ns])
    manifest = {"schema": SCHEMA, "binding": binding(root, environment, runner), "entries": entries}
    data = (json.dumps(manifest, sort_keys=True, separators=(",", ":")) + "\n").encode()
    temporary = root / MANIFEST.with_name(f".{MANIFEST.name}.{os.getpid()}")
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temporary, root / MANIFEST)
    return {"status": "recorded", "entries": len(entries), "manifest_bytes": len(data)}


def _load(root: Path) -> dict | None:
    path = root / MANIFEST
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_MANIFEST_BYTES:
        raise ValueError("recorded manifest is not a bounded regular file")
    manifest = json.loads(path.read_bytes())
    entries = manifest.get("entries") if isinstance(manifest, dict) else None
    if (manifest.get("schema") != SCHEMA or not isinstance(manifest.get("binding"), dict)
            or not isinstance(entries, list) or len(entries) > MAX_FILES):
        raise ValueError("recorded manifest has an unsupported shape")
    for entry in entries:
        if not (isinstance(entry, list) and len(entry) == 4 and isinstance(entry[0], str)
                and isinstance(entry[1], str) and len(entry[1]) == 64
                and all(isinstance(value, int) and not isinstance(value, bool) and 0 <= value < 2 ** 63
                        for value in entry[2:])):
            raise ValueError("recorded manifest has an invalid entry")
        relative = Path(entry[0])
        if relative.is_absolute() or ".." in relative.parts or not relative.parts:
            raise ValueError("recorded manifest has an uncontained path")
    return manifest


def restore(root: Path, environment: dict[str, str], runner=_command_text, now_ns=time.time_ns) -> dict:
    receipt = {"status": "no-record", "tracked": 0, "applied": 0, "already_current": 0,
               "changed": 0, "new": 0}
    build = root / ".build"
    if build.is_symlink() or not build.is_dir():
        receipt["status"] = "no-build"
        return receipt
    try:
        manifest = _load(root)
    except (ValueError, json.JSONDecodeError, UnicodeDecodeError, AttributeError) as error:
        receipt.update(status="refused", reason=str(error))
        return receipt
    if manifest is None:
        return receipt
    current = binding(root, environment, runner)
    drift = sorted(key for key in set(current) | set(manifest["binding"])
                   if current.get(key) != manifest["binding"].get(key))
    if drift:
        receipt.update(status="refused", reason="binding changed", drift=drift)
        return receipt
    recorded = {entry[0]: entry for entry in manifest["entries"]}
    tracked = tracked_files(root)
    receipt["tracked"] = len(tracked)
    ceiling = now_ns()
    for relative in tracked:
        entry = recorded.get(relative)
        if entry is None:
            receipt["new"] += 1
            continue
        path = root / relative
        try:
            info = path.lstat()
        except FileNotFoundError:
            continue
        if not stat.S_ISREG(info.st_mode) or info.st_size != entry[2]:
            receipt["changed"] += 1
            continue
        hashed = _sha256_file(path)
        # A future recorded time could hide a later edit; never replay one.
        if hashed is None or hashed[0] != entry[1] or entry[3] > ceiling:
            receipt["changed"] += 1
            continue
        if info.st_mtime_ns == entry[3]:
            receipt["already_current"] += 1
            continue
        os.utime(path, ns=(info.st_atime_ns, entry[3]), follow_symlinks=False)
        if path.lstat().st_mtime_ns != entry[3]:
            raise RuntimeError(f"mtime replay was not exact: {relative}")
        receipt["applied"] += 1
    receipt["status"] = "restored"
    return receipt


def _summary(command: str, receipt: dict) -> None:
    print(f"macOS input mtimes {command}: " + json.dumps(receipt, sort_keys=True), flush=True)
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as summary:
            summary.write(f"### macOS input mtimes ({command})\n\n| Field | Value |\n| --- | --- |\n")
            for key, value in sorted(receipt.items()):
                summary.write(f"| {key} | `{json.dumps(value) if not isinstance(value, str) else value}` |\n")
            summary.write("\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("record", "restore"))
    parser.add_argument("--root", type=Path, default=Path.cwd())
    args = parser.parse_args(argv)
    root = args.root.resolve()
    if args.command == "record":
        receipt = record(root, dict(os.environ))
    else:
        receipt = restore(root, dict(os.environ))
    _summary(args.command, receipt)
    return 0


if __name__ == "__main__":
    sys.exit(main())
