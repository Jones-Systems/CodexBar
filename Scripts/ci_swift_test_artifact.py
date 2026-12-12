#!/usr/bin/env python3
"""Same-run, same-path SwiftPM test build handoff; never execute archive metadata."""

from __future__ import annotations

import argparse
import collections
import concurrent.futures
import gzip
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import platform
import posixpath
import re
import shutil
import stat
import subprocess
import tarfile
import tempfile
import threading
import time
import zlib

from test_profiles import manifest_digest, selected_profile


SCHEMA = "codexbar.swift-test-build/v1"
NATIVE_SCHEMA = "codexbar.swift-test-build/v2"
# Coordinator-reviewed contract; native availability and cost require hosted proof.
ENABLE_NATIVE_COMPATIBILITY = True
MANIFEST = "manifest.json"
ARCHIVE = "build.tar.gz"
MAX_ENTRIES = 200000
MAX_PAYLOAD_BYTES = 12 * 1024 ** 3
MAX_ARCHIVE_BYTES = 4 * 1024 ** 3
MAX_MANIFEST_BYTES = 16 * 1024 ** 2
RESERVE_BYTES = 2 * 1024 ** 3
COMPRESS_BLOCK_BYTES = 2 * 1024 ** 2
STREAM_BUFFER_BYTES = 1024 ** 2
EXTRACT_INLINE_MAX_BYTES = 2 * 1024 ** 2
EXTRACT_MAX_INFLIGHT = 32
ARCHIVE_MAX_WORKERS = 4
# upload-artifact excludes hidden ancestors by default. Keep this owned root visible;
# the workflow uploads only the two named payload files, never the whole workspace.
ROOT_PREFIX = "swift-test-build-"
IDENTITY_FIELDS = frozenset({
    "repository", "source_revision", "run_id", "run_attempt", "workflow_ref", "workspace", "profile",
    "profile_manifest_sha256", "package_sha256", "resolved_sha256", "toolchain_id", "runner_os",
    "runner_arch", "image_os", "image_version",
})
# Apple build identifiers such as 25G83, 25G332 or 25A5316i.
OS_BUILD_PATTERN = re.compile(r"[0-9]{1,3}[A-Z][0-9]{1,5}[a-z]?")
PRODUCER_OS_BUILD_ENV = "CODEXBAR_TEST_PRODUCER_OS_BUILD"
# `fail` (default) refuses OS-build skew; `rebuild` lets an ordinary shard compile locally.
OS_SKEW_POLICY_ENV = "CODEXBAR_TEST_OS_SKEW_POLICY"
OS_SKEW_POLICIES = ("fail", "rebuild")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def identity(workspace, environment, swift_command, capture):
    require(environment.get("GITHUB_ACTIONS") == "true"
            and environment.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and environment.get("RUNNER_OS") == "macOS" and platform.system() == "Darwin",
            "compiled test handoff requires a GitHub-hosted macOS runner")
    require(environment.get("GITHUB_REPOSITORY") == "Jones-Systems/CodexBar", "unexpected repository")
    require(environment.get("RUNNER_ARCH") == "ARM64" and platform.machine() == "arm64",
            "compiled test handoff requires the selected ARM64 runner")
    workspace = Path(workspace)
    require(workspace.is_absolute() and workspace.resolve(strict=True) == workspace,
            "workspace must be canonical")
    require(str(workspace) == environment.get("GITHUB_WORKSPACE"), "workspace identity differs")
    fields = ("GITHUB_SHA", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT", "GITHUB_WORKFLOW_REF",
              "ImageOS", "ImageVersion")
    for key in fields:
        require(environment.get(key) and not any(c in environment[key] for c in "\r\n\0"),
                f"missing or invalid {key}")
    require(re.fullmatch(r"[0-9a-f]{40}", environment["GITHUB_SHA"]), "invalid source revision")
    for key in ("GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT"):
        require(re.fullmatch(r"[1-9][0-9]*", environment[key]), f"invalid {key}")

    def output(command):
        result = capture(command, timeout=30)
        result.check_returncode()
        return result.stdout.strip()

    commands = (
        ["git", "--no-optional-locks", "rev-parse", "HEAD"],
        ["git", "--no-optional-locks", "diff", "--quiet", "HEAD", "--"],
        ["/usr/bin/xcodebuild", "-version"],
        [*swift_command, "--version"],
        [*swift_command, "package", "--version"],
    )
    if getattr(capture, "_thread_safe", False):
        with concurrent.futures.ThreadPoolExecutor(max_workers=len(commands)) as pool:
            futures = [pool.submit(output, command) for command in commands]
            outputs = [future.result() for future in futures]
    else:
        outputs = [output(command) for command in commands]
    source = outputs[0]
    require(source == environment["GITHUB_SHA"], "checkout differs from workflow source")
    versions = outputs[2:]
    toolchain = hashlib.sha256(("\n".join(versions) + "\n").encode()).hexdigest()
    require(toolchain == environment.get("CODEXBAR_TEST_TOOLCHAIN_ID"), "toolchain fingerprint differs")
    return {
        "repository": environment["GITHUB_REPOSITORY"], "source_revision": source,
        "run_id": environment["GITHUB_RUN_ID"], "run_attempt": environment["GITHUB_RUN_ATTEMPT"],
        "workflow_ref": environment["GITHUB_WORKFLOW_REF"], "workspace": str(workspace),
        "profile": selected_profile(environment), "profile_manifest_sha256": manifest_digest(workspace),
        "package_sha256": sha256(workspace / "Package.swift"),
        "resolved_sha256": sha256(workspace / "Package.resolved"), "toolchain_id": toolchain,
        "runner_os": environment["RUNNER_OS"], "runner_arch": environment["RUNNER_ARCH"],
        "image_os": environment["ImageOS"], "image_version": environment["ImageVersion"],
    }


def transfer_root(workspace, raw):
    root = Path(raw)
    require(root.parent == workspace and root.name.startswith(ROOT_PREFIX)
            and root.is_dir() and not root.is_symlink() and root.resolve(strict=True) == root,
            "build transfer root must be a canonical owned workspace directory")
    return root


def test_manifest(test_ids):
    require(isinstance(test_ids, list) and test_ids and len(test_ids) <= MAX_ENTRIES
            and all(isinstance(name, str) and name and not any(c in name for c in "\r\n\0")
                    for name in test_ids), "invalid or empty discovery manifest")
    require(test_ids == sorted(set(test_ids)), "discovery manifest must be sorted and unique")
    return hashlib.sha256(("\n".join(test_ids) + "\n").encode()).hexdigest()


def member_path(raw):
    path = PurePosixPath(raw)
    require(path.parts and path.parts[0] == ".build" and str(path) == raw
            and not any(part in (".", "..") for part in path.parts)
            and not any(c in raw for c in "\\\r\n\0"), "unsafe archive member path")
    return path


def link_target(name, raw):
    require(raw and not raw.startswith("/") and not any(c in raw for c in "\\\r\n\0"),
            "unsafe archive symlink")
    target = posixpath.normpath(posixpath.join(posixpath.dirname(name), raw))
    require(target == ".build" or target.startswith(".build/"), "archive symlink escapes build tree")
    return target


def _archive_workers():
    return min(ARCHIVE_MAX_WORKERS, max(1, os.cpu_count() or 1))


def _compress_gzip_member(data):
    compressor = zlib.compressobj(1, zlib.DEFLATED, 16 + zlib.MAX_WBITS)
    return compressor.compress(data) + compressor.flush()


class _ParallelGzipHashWriter:
    """Stream tar bytes into standard concatenated RFC 1952 gzip members while hashing."""

    def __init__(self, path, max_bytes, *, workers=None, block_bytes=COMPRESS_BLOCK_BYTES):
        self._file = path.open("wb")
        self._max_bytes = max_bytes
        self._block_bytes = block_bytes
        self._hasher = hashlib.sha256()
        self.compressed_bytes = 0
        self.uncompressed_bytes = 0
        self._buffer = bytearray()
        worker_count = _archive_workers() if workers is None else max(1, workers)
        self._pool = concurrent.futures.ThreadPoolExecutor(max_workers=worker_count)
        self._pending = collections.deque()
        self._max_inflight = worker_count * 2
        self._closed = False

    def _drain_one(self):
        compressed = self._pending.popleft().result()
        self.compressed_bytes += len(compressed)
        require(self.compressed_bytes <= self._max_bytes, "compressed build budget exceeded")
        self._file.write(compressed)
        self._hasher.update(compressed)

    def _submit(self, chunk):
        self._pending.append(self._pool.submit(_compress_gzip_member, chunk))
        while self._pending and (len(self._pending) >= self._max_inflight or self._pending[0].done()):
            self._drain_one()

    def write(self, data):
        view = memoryview(data)
        length = len(view)
        if not length:
            return 0
        self.uncompressed_bytes += length
        block = self._block_bytes
        if not self._buffer and length >= block:
            offset = 0
            while length - offset >= block:
                self._submit(bytes(view[offset:offset + block]))
                offset += block
            if offset < length:
                self._buffer.extend(view[offset:])
            return length
        self._buffer.extend(view)
        while len(self._buffer) >= block:
            chunk = bytes(self._buffer[:block])
            del self._buffer[:block]
            self._submit(chunk)
        return length

    def tell(self):
        return self.uncompressed_bytes

    def flush(self):
        pass

    def close(self, *, abort=False):
        if self._closed:
            return
        self._closed = True
        try:
            if not abort:
                if self._buffer or self.uncompressed_bytes == 0:
                    self._submit(bytes(self._buffer))
                    self._buffer.clear()
                while self._pending:
                    self._drain_one()
        finally:
            self._pool.shutdown(wait=True, cancel_futures=abort)
            self._file.close()

    @property
    def hexdigest(self):
        return self._hasher.hexdigest()


PRUNED_ROOT_DIRS = frozenset({"repositories"})
PRUNED_BUILD_CONFIG_DIRS = frozenset({"debug", "release"})
PRUNED_CONFIG_SUBDIRS = frozenset({"ModuleCache", "index"})
PRUNED_NON_TRIPLE_DIRS = frozenset({"artifacts", "checkouts", "repositories", "plugins"})


def _is_pruned_build_dir(rel_parts):
    """Return True for compiler/VCS intermediate directories omitted from worker handoff archives.

    The producer's on-disk `.build` stays intact for incremental Actions caching and
    `ci_macos_input_mtimes.py`; only the exported worker archive excludes directories
    never read by `swift test --skip-build` or `swift test list --skip-build`.
    """
    depth = len(rel_parts)
    if depth == 1:
        return rel_parts[0] in PRUNED_ROOT_DIRS
    if depth == 3:
        if rel_parts[0] == "checkouts" and rel_parts[2] == ".git":
            return True
        if (rel_parts[0] not in PRUNED_NON_TRIPLE_DIRS
                and rel_parts[1] in PRUNED_BUILD_CONFIG_DIRS
                and (rel_parts[2] in PRUNED_CONFIG_SUBDIRS or rel_parts[2].endswith(".build"))):
            return True
    return False


def _inventory_with_stats(build):
    require(build.is_dir() and not build.is_symlink(), "producer build tree is absent or symlinked")
    build_resolved = build.resolve(strict=True)
    entries = [(build, build.lstat())]
    included_parts = {()}
    symlinks = []
    pending = [(build, ())]
    total = 0
    has_xctest = False
    has_description = False
    while pending:
        directory, dir_parts = pending.pop()
        with os.scandir(directory) as listing:
            children = sorted(listing, key=lambda item: item.name)
        for child in children:
            rel_parts = (*dir_parts, child.name)
            path = Path(child.path)
            info = child.stat(follow_symlinks=False)
            mode = info.st_mode
            if stat.S_ISDIR(mode) and _is_pruned_build_dir(rel_parts):
                continue
            require(stat.S_ISREG(mode) or stat.S_ISDIR(mode) or stat.S_ISLNK(mode),
                    "unsupported producer build entry")
            entries.append((path, info))
            included_parts.add(rel_parts)
            require(len(entries) <= MAX_ENTRIES, "build tree entry budget exceeded")
            if stat.S_ISREG(mode):
                total += info.st_size
                require(total <= MAX_PAYLOAD_BYTES, "build tree byte budget exceeded")
                if child.name == "description.json":
                    has_description = True
            elif stat.S_ISDIR(mode):
                pending.append((path, rel_parts))
                if child.name.endswith(".xctest"):
                    has_xctest = True
            else:
                resolved = path.resolve(strict=True)
                require(resolved.is_relative_to(build_resolved), "producer symlink escapes build tree")
                symlinks.append(resolved)
                if child.name.endswith(".xctest") and resolved.is_dir():
                    has_xctest = True
                if child.name == "description.json":
                    has_description = True
    for resolved in symlinks:
        require(resolved.relative_to(build_resolved).parts in included_parts,
                "producer symlink targets pruned build entry")
    require(has_xctest, "producer has no built XCTest bundle")
    require(has_description, "SwiftPM build description is absent")
    return entries, total


def inventory(build):
    entries, total = _inventory_with_stats(build)
    return [path for path, _ in entries], total


def _write_archive(workspace, archive_path, entries):
    writer = _ParallelGzipHashWriter(archive_path, MAX_ARCHIVE_BYTES)
    workspace_prefix = str(workspace)
    prefix_len = len(workspace_prefix) + (0 if workspace_prefix.endswith("/") else 1)
    aborted = True
    try:
        with tarfile.open(fileobj=writer, mode="w", copybufsize=STREAM_BUFFER_BYTES) as archive:
            for path, st in entries:
                name = str(path)[prefix_len:]
                member_path(name)
                info = tarfile.TarInfo(name)
                info.uid = info.gid = 0
                info.uname = info.gname = ""
                info.mode = stat.S_IMODE(st.st_mode) & 0o777
                info.mtime = int(st.st_mtime)
                if stat.S_ISLNK(st.st_mode):
                    # SwiftPM can cache absolute links; the same build-tree target is portable within this archive.
                    info.type = tarfile.SYMTYPE
                    info.linkname = os.path.relpath(path.resolve(strict=True), path.parent)
                    link_target(name, info.linkname)
                    archive.addfile(info)
                elif stat.S_ISREG(st.st_mode):
                    info.type, info.linkname = tarfile.REGTYPE, ""
                    with path.open("rb") as content:
                        actual_size = os.fstat(content.fileno()).st_size
                        require(actual_size == st.st_size, "producer build file changed during export")
                        info.size = actual_size
                        archive.addfile(info, content)
                else:
                    info.type, info.linkname = tarfile.DIRTYPE, ""
                    archive.addfile(info)
        writer.close(abort=False)
        aborted = False
        return writer.hexdigest, writer.compressed_bytes
    finally:
        if aborted:
            writer.close(abort=True)


def export_build(workspace, root, current, test_ids, *, resolve_native_runtime=None):
    root = transfer_root(workspace, str(root))
    require(not any(root.iterdir()), "build transfer output must be empty")
    discovery = test_manifest(test_ids)
    entries, total = _inventory_with_stats(workspace / ".build")
    # gzip can slightly expand incompressible input; include tar headers and its worst-case overhead.
    estimate = total + total // 100 + len(entries) * 2048 + 1024 ** 2
    require(shutil.disk_usage(root).free >= RESERVE_BYTES + min(estimate, MAX_ARCHIVE_BYTES),
            "insufficient storage for build archive and residual reserve")
    try:
        archive_sha256, archive_bytes = _write_archive(workspace, root / ARCHIVE, entries)
        native_runtime = resolve_native_runtime() if resolve_native_runtime is not None else None
        manifest = {
            "schema": SCHEMA, "identity": current, "archive_sha256": archive_sha256,
            "archive_bytes": archive_bytes, "payload_bytes": total,
            "entries": len(entries), "test_ids": test_ids, "discovery_sha256": discovery,
        }
        if native_runtime is not None:
            manifest["schema"] = NATIVE_SCHEMA
            manifest["native_runtime"] = native_runtime
        encoded = (json.dumps(manifest, sort_keys=True) + "\n").encode()
        require(len(encoded) <= MAX_MANIFEST_BYTES, "build manifest budget exceeded")
        with (root / MANIFEST).open("xb") as output:
            output.write(encoded)
        return manifest, hashlib.sha256(encoded).hexdigest()
    except BaseException:
        for name in (MANIFEST, ARCHIVE):
            (root / name).unlink(missing_ok=True)
        raise


def require_identity(producer, current):
    if producer == current:
        return

    def public_value(value):
        # Identity contains public CI identifiers, never arbitrary manifest metadata.
        if not isinstance(value, str):
            return "<non-string>"
        return value if len(value) <= 256 else "<oversized>"

    differences = {}
    if isinstance(producer, dict) and isinstance(current, dict):
        for key in sorted(IDENTITY_FIELDS):
            if (key in producer) != (key in current) or producer.get(key) != current.get(key):
                differences[key] = {
                    "producer": public_value(producer[key]) if key in producer else "<missing>",
                    "worker": public_value(current[key]) if key in current else "<missing>",
                }
        if set(producer) - IDENTITY_FIELDS or set(current) - IDENTITY_FIELDS:
            differences["schema"] = "unrecognized identity fields (values omitted)"
    else:
        differences["schema"] = "identity must be an object (value omitted)"
    raise ValueError("build identity differs from this source/profile/run/toolchain/runner; mismatches="
                     + json.dumps(differences, sort_keys=True, ensure_ascii=True))


def local_os_build():
    value = subprocess.check_output(["/usr/bin/sw_vers", "-buildVersion"], text=True, timeout=30).strip()
    require(OS_BUILD_PATTERN.fullmatch(value), "local macOS build version is missing or malformed")
    return value


def record_os_build(environment):
    path = environment.get("GITHUB_OUTPUT")
    require(path, "GITHUB_OUTPUT is required to record the macOS build version")
    value = local_os_build()
    with open(path, "a") as output:
        output.write(f"os-build={value}\n")


def os_build_mode(producer, shard, policy):
    """Route one shard: `handoff` restores the producer build, `rebuild` compiles locally.

    Only a well-formed OS build difference under the `rebuild` policy permits local
    compilation. Every other handoff check (identity, integrity, discovery) stays strict
    and runs only in `handoff` mode, so corrupt or foreign artifacts still fail.
    """
    require(policy in OS_SKEW_POLICIES, "macOS build skew policy is invalid")
    require(isinstance(producer, str) and OS_BUILD_PATTERN.fullmatch(producer),
            "producer macOS build version is missing or malformed")
    require(isinstance(shard, str) and OS_BUILD_PATTERN.fullmatch(shard),
            "local macOS build version is missing or malformed")
    if producer == shard:
        return "handoff"
    require(policy == "rebuild",
            f"macOS build mismatch: producer={producer} shard={shard}. "
            "Rerun all jobs to start a new producer and both shards.")
    return "rebuild"


def check_os_build(environment):
    policy = environment.get(OS_SKEW_POLICY_ENV, "fail")
    require(policy in OS_SKEW_POLICIES, "macOS build skew policy is invalid")
    producer = environment.get(PRODUCER_OS_BUILD_ENV, "")
    require(OS_BUILD_PATTERN.fullmatch(producer), "producer macOS build version is missing or malformed")
    output_path = environment.get("GITHUB_OUTPUT")
    # A rebuild-capable shard must be able to route later steps; never guess the mode.
    require(policy == "fail" or output_path, "GITHUB_OUTPUT is required to record the shard build mode")
    local = local_os_build()
    mode = os_build_mode(producer, local, policy)
    if output_path:
        with open(output_path, "a") as output:
            output.write(f"mode={mode}\nproducer-os-build={producer}\nshard-os-build={local}\n")
    if mode == "rebuild":
        print(f"::warning title=macOS build skew::producer={producer} shard={local}; "
              "fallback: rebuilt test products on this shard", flush=True)
        summary = environment.get("GITHUB_STEP_SUMMARY")
        if summary:
            with open(summary, "a") as output:
                output.write("### macOS build skew\n\n| Field | Value |\n| --- | --- |\n"
                             f"| Fallback | `rebuilt` |\n| Producer macOS build | `{producer}` |\n"
                             f"| Shard macOS build | `{local}` |\n\n")
    return mode


def native_precheck(workspace, capture, swift_command=None):
    if not ENABLE_NATIVE_COMPATIBILITY:
        return None
    import ci_swift_test_native as native
    started = time.monotonic()
    state = {"host": None, "reason": None, "host_seconds": 0.0}
    try:
        state["host"] = native.Host(workspace, workspace / ".build", dict(os.environ), capture,
                                    swift_command=swift_command)
    except native.UnsupportedRuntime as error:
        state["reason"] = str(error)
        if getattr(error, "diagnostic", None) is not None:
            state["diagnostic"] = error.diagnostic
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        state["reason"] = "native-host-evidence-unavailable"
    state["host_seconds"] = time.monotonic() - started
    return state


def native_finish(state, build, *, include_build=True):
    import ci_swift_test_native as native
    if state["host"] is None:
        state["closure_work"] = None
        payload = {"status": "unavailable", "reason": state["reason"]}
        if state.get("diagnostic") is not None:
            payload["diagnostic"] = state["diagnostic"]
        return payload, 0.0
    state["host"].build = build
    started = time.monotonic()
    try:
        fingerprint = state["host"].closure() if include_build else state["host"].closure(include_build=False)
        payload = {"status": "complete", "fingerprint": fingerprint}
    except native.UnsupportedRuntime as error:
        payload = {"status": "unavailable", "reason": str(error)}
        if getattr(error, "diagnostic", None) is not None:
            payload["diagnostic"] = error.diagnostic
    except OSError:
        payload = {"status": "unavailable", "reason": "native-runtime-file-unavailable"}
    finally:
        work = getattr(state["host"], "closure_work", None)
        try:
            state["closure_work"] = dict(native.validate_work(work)) if work is not None else None
        except native.UnsupportedRuntime:
            # Observability data never changes proof or fallback admission.
            state["closure_work"] = None
    return payload, time.monotonic() - started


def native_payload(value):
    require(isinstance(value, dict), "invalid native runtime proof")
    if value.get("status") == "unavailable":
        require(set(value) == {"status", "reason"} | ({"diagnostic"} if "diagnostic" in value else set())
                and isinstance(value["reason"], str)
                and re.fullmatch(r"[a-z0-9-]{1,80}", value["reason"]), "invalid native unavailability reason")
        if "diagnostic" in value:
            import ci_swift_test_native as native
            native.validate_diagnostic(value["diagnostic"])
    else:
        require(set(value) == {"status", "fingerprint"} and value["status"] == "complete",
                "invalid native runtime proof status")
        fingerprint = value["fingerprint"]
        require(isinstance(fingerprint, dict) and set(fingerprint) == {"schema", "context", "entries", "edges"}
                and fingerprint["schema"] == "codexbar.swift-test-native/v1"
                and all(isinstance(fingerprint[key], dict) for key in ("context", "entries", "edges")),
                "incomplete native runtime proof")
    return value


def read_manifest(root, expected_sha256, current, native_state=None):
    require(re.fullmatch(r"[0-9a-f]{64}", expected_sha256 or ""), "producer manifest hash is required")
    path = root / MANIFEST
    require(path.is_file() and not path.is_symlink() and path.stat().st_size <= MAX_MANIFEST_BYTES,
            "build manifest is absent or oversized")
    require(sha256(path) == expected_sha256, "build manifest integrity mismatch")
    manifest = json.loads(path.read_bytes())
    fields = {"schema", "identity", "archive_sha256", "archive_bytes", "payload_bytes",
              "entries", "test_ids", "discovery_sha256"}
    modern = manifest.get("schema") == NATIVE_SCHEMA
    require(set(manifest) == fields | ({"native_runtime"} if modern else set())
            and (modern and ENABLE_NATIVE_COMPATIBILITY or manifest["schema"] == SCHEMA),
            "unsupported build manifest")
    proof = native_payload(manifest["native_runtime"]) if modern else None
    ready = (proof is not None and proof["status"] == "complete" and native_state is not None
             and native_state["host"] is not None)
    if ready:
        # Image revision alone is provenance; every other original field stays exact.
        require(isinstance(manifest["identity"], dict) and set(manifest["identity"]) == set(current),
                "invalid build identity fields")
        version = manifest["identity"]["image_version"]
        require(isinstance(version, str) and 0 < len(version) <= 256
                and not any(c in version for c in "\r\n\0"), "invalid producer image provenance")
        require_identity({key: value for key, value in manifest["identity"].items() if key != "image_version"},
                         {key: value for key, value in current.items() if key != "image_version"})
        producer_context = proof["fingerprint"]["context"]
        host_context = native_state["host"].context
        if producer_context != host_context:
            # Emit only field names from the locally constructed context.
            differences = {
                "fields": sorted(key for key, value in host_context.items()
                                 if key not in producer_context or producer_context[key] != value),
                "unexpected_fields": any(key not in host_context for key in producer_context),
            }
            raise ValueError("native host identity differs before restore; context_differences="
                             + json.dumps(differences, sort_keys=True, ensure_ascii=True))
    else:
        require_identity(manifest["identity"], current)
    for key, ceiling in (("archive_bytes", MAX_ARCHIVE_BYTES), ("payload_bytes", MAX_PAYLOAD_BYTES),
                         ("entries", MAX_ENTRIES)):
        require(type(manifest[key]) is int and 0 < manifest[key] <= ceiling, f"invalid {key}")
    require(test_manifest(manifest["test_ids"]) == manifest["discovery_sha256"], "discovery integrity mismatch")
    require(re.fullmatch(r"[0-9a-f]{64}", manifest["archive_sha256"] or ""), "invalid build archive hash")
    archive = root / ARCHIVE
    require(archive.is_file() and not archive.is_symlink()
            and archive.stat().st_size == manifest["archive_bytes"], "build archive size mismatch")
    require(sha256(archive) == manifest["archive_sha256"], "build archive integrity mismatch")
    return manifest


def _write_extracted_bytes(path, data, mode):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        view = memoryview(data)
        written = 0
        while written < len(view):
            written += os.write(fd, view[written:])
        os.fchmod(fd, mode)
    finally:
        os.close(fd)


def _write_extracted_stream(path, content, expected_size, mode):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "wb") as output:
            fd = None
            written = 0
            while chunk := content.read(STREAM_BUFFER_BYTES):
                output.write(chunk)
                written += len(chunk)
            require(written == expected_size, "truncated archive member")
            os.fchmod(output.fileno(), mode)
    finally:
        if fd is not None:
            os.close(fd)


def extract_build(archive_path, destination, manifest):
    seen_kind = {}
    required_dirs = set()
    created_dirs = set()
    links = []
    total = 0
    errors = []
    error_lock = threading.Lock()
    sem = threading.BoundedSemaphore(EXTRACT_MAX_INFLIGHT)

    def ensure_dir(rel_dir):
        if rel_dir and rel_dir != "." and rel_dir not in created_dirs:
            (destination / rel_dir).mkdir(parents=True, exist_ok=True)
            cur = rel_dir
            while cur and cur != "." and cur not in created_dirs:
                created_dirs.add(cur)
                cur = posixpath.dirname(cur)

    def write_task(target_path, payload, mode):
        try:
            _write_extracted_bytes(target_path, payload, mode)
        except BaseException as exc:
            with error_lock:
                errors.append(exc)
        finally:
            sem.release()

    pool = concurrent.futures.ThreadPoolExecutor(max_workers=_archive_workers())
    aborted = True
    try:
        # Single-pass streaming into the owned staging directory; tarfile.extract/extractall are never used.
        # Every member, ancestor, mode, and budget check runs before writing, and symlinks are created last.
        with gzip.open(archive_path, "rb") as gz:
            buffered = io.BufferedReader(gz, buffer_size=STREAM_BUFFER_BYTES)
            with tarfile.open(fileobj=buffered, mode="r|", copybufsize=STREAM_BUFFER_BYTES) as archive:
                for info in archive:
                    if errors:
                        raise errors[0]
                    name = info.name
                    path = member_path(name)
                    require(name not in seen_kind, "duplicate archive member")
                    is_dir = info.isdir()
                    is_reg = info.isreg()
                    is_sym = info.issym()
                    require(is_dir or is_reg or is_sym, "unsupported archive member type")
                    require(info.mode & ~0o777 == 0, "unsafe archive mode")
                    require(info.size >= 0 and (is_reg or info.size == 0), "invalid archive member size")

                    parent = posixpath.dirname(name)
                    while parent and parent != ".":
                        parent_kind = seen_kind.get(parent)
                        if parent_kind is not None:
                            require(parent_kind == "d", "archive member has a non-directory ancestor")
                        if parent in required_dirs:
                            break
                        required_dirs.add(parent)
                        parent = posixpath.dirname(parent)
                    if not is_dir:
                        require(name not in required_dirs, "archive member has a non-directory ancestor")

                    total += info.size
                    seen_kind[name] = "d" if is_dir else ("f" if is_reg else "l")
                    require(len(seen_kind) <= manifest["entries"] and total <= manifest["payload_bytes"],
                            "archive exceeds declared budget")

                    if is_dir:
                        ensure_dir(name)
                    elif is_reg:
                        ensure_dir(posixpath.dirname(name))
                        dest_path = destination / name
                        with archive.extractfile(info) as content:
                            if info.size <= EXTRACT_INLINE_MAX_BYTES:
                                data = content.read()
                                require(len(data) == info.size, "truncated archive member")
                                sem.acquire()
                                if errors:
                                    sem.release()
                                    raise errors[0]
                                pool.submit(write_task, dest_path, data, info.mode)
                            else:
                                _write_extracted_stream(dest_path, content, info.size, info.mode)
                    else:
                        links.append((path, info.linkname, link_target(name, info.linkname)))
        pool.shutdown(wait=True)
        aborted = False
        if errors:
            raise errors[0]
        require(len(seen_kind) == manifest["entries"] and total == manifest["payload_bytes"],
                "archive differs from declared inventory")
        require(seen_kind.get(".build") == "d", "archive build root is absent")
        for _, _, target in links:
            require(target in seen_kind, "archive symlink target is absent")
        for path, raw_linkname, _ in links:
            ensure_dir(posixpath.dirname(str(path)))
            (destination / path).symlink_to(raw_linkname)
        build_dest = (destination / ".build").resolve(strict=True)
        for path, _, _ in links:
            require((destination / path).resolve(strict=True).is_relative_to(build_dest),
                    "archive symlink chain escapes build tree")
    finally:
        if aborted:
            pool.shutdown(wait=True, cancel_futures=True)


def restore_build(workspace, root, expected_sha256, current, native_state=None, native_observer=None):
    root = transfer_root(workspace, str(root))
    require(not os.path.lexists(workspace / ".build"), "worker build tree already exists; refusing replacement")
    manifest = read_manifest(root, expected_sha256, current, native_state)
    require(shutil.disk_usage(workspace).free >= RESERVE_BYTES + manifest["payload_bytes"],
            "insufficient storage for build restore and residual reserve")
    with tempfile.TemporaryDirectory(prefix=".swift-test-restore-", dir=workspace) as temporary:
        stage = Path(temporary)
        extract_build(root / ARCHIVE, stage, manifest)
        if native_state is not None:
            actual, seconds = native_finish(native_state, stage / ".build")
            expected = manifest.get("native_runtime", {"status": "unavailable", "reason": "legacy-manifest"})
            complete = expected["status"] == actual["status"] == "complete"
            status = "rejected"
            try:
                if complete:
                    import ci_swift_test_native as native
                    native.same_native_fingerprint(expected["fingerprint"], actual["fingerprint"])
                else:
                    # Missing API/SDK/closure evidence never permits a different image.
                    require_identity(manifest["identity"], current)
                status = "verified"
            finally:
                if native_observer is not None:
                    native_observer(mode="complete-fingerprint" if complete else "exact-image-fallback",
                                    status=status, producer_image=manifest["identity"]["image_version"],
                                    worker_image=current["image_version"], host_seconds=native_state["host_seconds"],
                                    closure_seconds=seconds,
                                    work=native_state.get("closure_work"),
                                    reason=None if complete else actual.get("reason", expected.get("reason")),
                                    diagnostic=None if complete else actual.get("diagnostic", expected.get("diagnostic")))
        require(not os.path.lexists(workspace / ".build"), "worker build tree appeared during restore")
        (stage / ".build").rename(workspace / ".build")
    return manifest


def cleanup_restored_build(workspace, identity, cleanup_safe):
    build = workspace / ".build"
    require(cleanup_safe, "preserving restored build after unproved process drain")
    info = build.lstat()
    require(build.is_dir() and not build.is_symlink() and (info.st_dev, info.st_ino) == identity,
            "preserving restored build after directory identity changed")
    shutil.rmtree(build)
    require(not os.path.lexists(build), "restored build cleanup failed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("prepare-transfer", "cleanup-transfer", "record-os-build",
                                            "check-os-build"))
    args = parser.parse_args()
    if args.command in ("record-os-build", "check-os-build"):
        # Neither command needs a workspace or touches the transfer tree.
        try:
            (record_os_build if args.command == "record-os-build" else check_os_build)(os.environ)
        except (ValueError, OSError, subprocess.SubprocessError) as error:
            raise SystemExit(f"{args.command}: {error}") from None
        return
    workspace = Path(os.environ["GITHUB_WORKSPACE"])
    require(workspace.resolve(strict=True) == workspace, "workspace must be canonical")
    if args.command == "prepare-transfer":
        root = Path(tempfile.mkdtemp(prefix=ROOT_PREFIX, dir=workspace))
        info = root.stat()
        try:
            with open(os.environ["GITHUB_ENV"], "a") as output:
                output.write(f"CODEXBAR_TEST_BUILD_ROOT={root}\n")
                output.write(f"CODEXBAR_TEST_BUILD_ROOT_ID={info.st_dev}:{info.st_ino}\n")
        except BaseException:
            root.rmdir()
            raise
    else:
        root = transfer_root(workspace, os.environ["CODEXBAR_TEST_BUILD_ROOT"])
        info = root.stat()
        require(f"{info.st_dev}:{info.st_ino}" == os.environ["CODEXBAR_TEST_BUILD_ROOT_ID"],
                "preserving transfer root after directory identity changed")
        shutil.rmtree(root)
        require(not os.path.lexists(root), "build transfer cleanup failed")


if __name__ == "__main__":
    main()
