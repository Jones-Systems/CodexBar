#!/usr/bin/env python3
"""Bounded native runtime identity for the explicit compiled-test handoff.

Apple formats/APIs: xnu EXTERNAL_HEADERS/mach-o/{loader,fat}.h and dyld
include/mach-o/{dyld,dyld_priv}.h. No artifact-provided command or code is run.
"""

from __future__ import annotations

import concurrent.futures
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import platform
import posixpath
import re
import shutil
import stat
import struct
import threading
import time


SCHEMA = "codexbar.swift-test-native/v1"
MAX_SECONDS = 90
MAX_HASH_BYTES = 2 * 1024 ** 3
MAX_FILE_BYTES = 512 * 1024 ** 2
MAX_SCAN_ENTRIES = 50000
MAX_IMAGES = 512
MAX_QUERIES = 4096
MAX_COMMAND_BYTES = 1024 ** 2
MAX_COMMANDS = 4096
MAX_CONTEXTS = 4096
MAX_CHAIN = 32
MAX_EDGES = 16384
MAX_CANDIDATES = 128
MAX_DIAGNOSTIC_ITEMS = 64
MAX_CACHED_LABELS = 1024
MAX_DECLARATION_INSPECTIONS = 4096
MAX_ALIAS_COMPONENTS = 32
ARM64 = 0x100000C
# Apple Architecture.cpp: generic, v8, old arm64e, versioned user-space arm64e.
# Unknown/future/kernel ABI flags do not qualify a complete proof.
ARM64_SUBTYPES = {0, 1, 2, 0x80000002}
LOADABLE_KINDS = {2, 6, 7, 8}
NONLOADABLE_KINDS = {1, 4, 9, 10}  # object, core dump, linker stub, dSYM
LOADS = {0xC, 0x80000018, 0x8000001F, 0x80000023, 0x20}
WEAK = 0x80000018
SYSTEM_ROOTS = (Path("/usr/lib"), Path("/System/Library/Frameworks"),
                Path("/System/Library/PrivateFrameworks"))
# Observed dependencies installed outside the Xcode bundle.
# Traverse declared dependencies only; never enumerate these roots or their parents.
APPLE_RUNTIME_FRAMEWORKS = (Path("/Library/Developer/PrivateFrameworks/CoreDevice.framework"),
                            Path("/Library/Developer/PrivateFrameworks/CoreDeviceUtilities.framework"),
                            Path("/Library/Apple/System/Library/PrivateFrameworks/Mercury.framework"),
                            Path("/Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework"),
                            Path("/Library/Apple/System/Library/PrivateFrameworks/DeviceInterface.framework"))
# A reached weak import from the hashed MobileDevice image in run 40143266253.
# Exact file membership only: its directory, siblings and children are not roots.
APPLE_RUNTIME_FILES = (Path("/Library/Apple/usr/appleinternal/lib/libMobileRestoreInternalExtensions.dylib"),)
# Exact first-link metadata from hosted run 40141076460. No generic escape exception.
APPLE_FRAMEWORK_ALIASES = ((Path("/System/Library/PrivateFrameworks/MobileDevice.framework"),
                            "../../../Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework",
                            Path("/Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework")),)
TEST_LAUNCHERS = ("xctest", "swiftpm-xctest-helper", "swiftpm-testing-helper")
_MACHO_MAGICS = frozenset({
    b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf",
    b"\xbe\xba\xfe\xca", b"\xbf\xba\xfe\xca", b"\xfe\xed\xfa\xcf",
    b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xce",
})


def _is_under(path_str, root_str):
    """Fast normalized POSIX containment check matching Path(path_str).is_relative_to(Path(root_str))."""
    return path_str == root_str or (root_str == "/" and path_str.startswith("/")) or path_str.startswith(root_str + "/")


def _is_under_any(path_str, roots):
    for root in roots:
        if _is_under(path_str, str(root)):
            return True
    return False


def framework_alias_record(source, raw_target, target):
    return {"source":str(source), "target":str(target),
            "raw_target_sha256":hashlib.sha256(os.fsencode(raw_target)).hexdigest()}


class UnsupportedRuntime(ValueError):
    """Incomplete proof: the caller must retain the original exact-image gate."""


def need(condition, reason):
    if not condition:
        raise UnsupportedRuntime(reason)


class Budget:
    def __init__(self):
        self.started = time.monotonic()
        self.hash_bytes = 0
        self.scan_entries = 0
        self.queries = 0
        self.hashes = {}
        self._lock = threading.Lock()

    def tick(self):
        need(time.monotonic() - self.started < MAX_SECONDS, "native-identity-time-budget")

    def digest(self, path):
        self.tick()
        info = path.stat()
        need(stat.S_ISREG(info.st_mode) and info.st_size <= MAX_FILE_BYTES, "native-file-budget")
        identity = (str(path.resolve(strict=True)), info.st_dev, info.st_ino, info.st_size,
                    info.st_mtime_ns, info.st_ctime_ns)
        with self._lock:
            cached = self.hashes.get(identity)
            if cached is not None:
                return cached
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            while chunk := stream.read(4 * 1024 ** 2):
                self.tick()
                digest.update(chunk)
        after = path.stat()
        need((info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
             == (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns, after.st_ctime_ns),
             "native-file-changed")
        value = digest.hexdigest()
        with self._lock:
            cached = self.hashes.get(identity)
            if cached is not None:
                return cached
            self.hash_bytes += info.st_size
            need(self.hash_bytes <= MAX_HASH_BYTES, "native-hash-byte-budget")
            self.hashes[identity] = value
            return value


def safe_absolute(raw):
    need(isinstance(raw, str) and 0 < len(raw) < 4096
         and not any(c in raw for c in "\\\0\r\n"), "invalid-native-path")
    try:
        raw.encode("utf-8", errors="strict")
    except UnicodeEncodeError as error:
        raise UnsupportedRuntime("invalid-native-path-encoding") from error
    path = PurePosixPath(raw)
    need(path.is_absolute() and str(path) == raw and ".." not in path.parts, "invalid-native-path")
    return Path(raw)


def rpath_suffix(raw):
    """Ordinary relative suffix, or the bounded observed NAME/../LEAF form."""
    parts = PurePosixPath(raw).parts
    need(raw and not raw.startswith("/") and str(PurePosixPath(raw)) == raw,
         "unsafe-rpath-dependency")
    if ".." in parts:
        need(len(parts) == 3 and parts[1] == ".." and parts[0] not in {".", ".."}
             and parts[2] not in {".", ".."}
             and not any(part.startswith("@") for part in (parts[0], parts[2]))
             and not any(ord(character) < 32 or ord(character) == 127 or character == "\\" for character in raw),
             "unsafe-rpath-dependency")
        try:
            need(len(raw.encode("utf-8", errors="strict")) < 4096, "unsafe-rpath-dependency")
        except UnicodeEncodeError as error:
            raise UnsupportedRuntime("unsafe-rpath-dependency") from error
    return ".." in parts


def validate_environment(environment):
    if any(key.startswith(("DYLD_", "SWIFTPM_PLATFORM_PATH_")) or key in {
        "TOOLCHAINS", "SDKROOT", "SWIFT_EXEC", "SWIFT_EXEC_MANIFEST", "SWIFT_DRIVER_SWIFT_FRONTEND_EXEC",
        "SWIFTPM_CUSTOM_BIN_DIR", "SWIFTPM_CUSTOM_BINDIR", "SWIFTPM_CUSTOM_LIBS_DIR", "SWIFTPM_PD_LIBS",
        "SWIFT_TESTING_PATH", "SWIFTPM_TESTS_MODULECACHE", "CC", "CXX", "LIBTOOL", "AR",
    } for key, value in environment.items() if value):
        # An injected loader is a rejected request, not unavailable evidence/fallback.
        raise ValueError("native-loader-or-toolchain-override")


def validate_work(value):
    fields = {"images", "attempted_edges", "resolved_edges", "memo_hits", "memo_misses", "processes"}
    need(isinstance(value, dict) and set(value) == fields
         and all(type(item) is int and item >= 0 for item in value.values())
         and value["images"] <= MAX_IMAGES
         and value["resolved_edges"] <= value["attempted_edges"] <= MAX_EDGES + 1
         and value["memo_misses"] <= MAX_CONTEXTS + 1
         and value["processes"] <= MAX_CONTEXTS + 1
         and value["memo_hits"] <= MAX_EDGES + MAX_CONTEXTS + 1, "invalid-native-work-counters")
    return value


def validate_diagnostic(value):
    """Closed, bounded data only. A manifest diagnostic never selects a file or command."""
    def text(value, nullable=False):
        return (nullable and value is None) or (isinstance(value, str) and 0 < len(value) <= 512
            and not any(ord(character) < 32 for character in value))

    def digest(value):
        return value is None or (isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value))

    if isinstance(value, dict) and value.get("type") == "resolver":
        fields = {"type", "loader", "install_name", "executable", "mode", "chain", "rpaths", "candidates", "truncated"}
        optional = {key for key in ("file", "unapproved_declarations", "location", "rpath_join", "work") if key in value}
        need(set(value) == fields | optional
             and text(value["loader"]) and text(value["install_name"], True) and text(value["executable"], True)
             and isinstance(value["mode"], str) and value["mode"] in {"plain", "swiftpm-test", "audit"}
             and type(value["truncated"]) is bool,
             "invalid-native-diagnostic")
        if "work" in value:
            validate_work(value["work"])
        if "rpath_join" in value:
            item = value["rpath_join"]
            need(isinstance(item, dict) and set(item) == {
                "path", "root", "canonical", "missing", "hops", "cache_absent"}
                and text(item["path"]) and text(item["root"])
                and text(item["canonical"], True) and text(item["missing"], True)
                and isinstance(item["hops"], list) and len(item["hops"]) <= MAX_ALIAS_COMPONENTS
                and isinstance(item["cache_absent"], list) and len(item["cache_absent"]) <= 2
                and all(text(path) for path in item["cache_absent"]), "invalid-native-diagnostic")
            for hop in item["hops"]:
                need(isinstance(hop, dict) and set(hop) == {"path", "kind", "raw_target_sha256"}
                     and text(hop["path"]) and isinstance(hop["kind"], str)
                     and hop["kind"] in {"parent", "directory", "file", "link", "missing"}
                     and digest(hop["raw_target_sha256"])
                     and (hop["raw_target_sha256"] is not None) == (hop["kind"] == "link"),
                     "invalid-native-diagnostic")
        for field in ("chain", "rpaths", "candidates"):
            need(isinstance(value[field], list) and len(value[field]) <= MAX_DIAGNOSTIC_ITEMS,
                 "invalid-native-diagnostic")
        for item in value["chain"]:
            need(isinstance(item, dict) and set(item) == {"path", "subtype"} and text(item["path"])
                 and type(item["subtype"]) is int and 0 <= item["subtype"] <= 0xFFFFFFFF,
                 "invalid-native-diagnostic")
        for item in value["rpaths"]:
            need(isinstance(item, dict) and set(item) == {"loader", "raw", "expanded"}
                 and all(text(item[key], key == "expanded") for key in item), "invalid-native-diagnostic")
        for item in value["candidates"]:
            need(isinstance(item, dict) and set(item) == {"path", "canonical", "kind", "sha256"}
                 and text(item["path"]) and text(item["canonical"], True) and digest(item["sha256"])
                 and isinstance(item["kind"], str)
                 and item["kind"] in {"uninspected", "missing", "bundled", "xcode", "system-file",
                                     "system-cache", "system-swift-shim", "developer-framework", "apple-runtime-file"},
                 "invalid-native-diagnostic")
        if "unapproved_declarations" in value:
            items = value["unapproved_declarations"]
            need(isinstance(items, list) and len(items) <= MAX_DIAGNOSTIC_ITEMS, "invalid-native-diagnostic")
            for item in items:
                need(isinstance(item, dict) and set(item) == {
                    "loader", "loader_sha256", "subtype", "install_name", "weak", "dylinker"}
                    and text(item["loader"]) and text(item["install_name"])
                    and isinstance(item["loader_sha256"], str) and digest(item["loader_sha256"])
                    and type(item["subtype"]) is int and 0 <= item["subtype"] <= 0xFFFFFFFF
                    and type(item["weak"]) is bool and type(item["dylinker"]) is bool,
                    "invalid-native-diagnostic")
        if "location" in value:
            item = value["location"]
            need(isinstance(item, dict) and set(item) == {
                "path", "root", "canonical", "root_canonical", "first_symlink", "status"}
                and all(text(item[key]) for key in ("path", "root", "canonical", "root_canonical"))
                and isinstance(item["status"], str)
                and item["status"] in {"first-link", "no-link", "metadata-unavailable", "budget"},
                "invalid-native-diagnostic")
            link = item["first_symlink"]
            need((link is not None) == (item["status"] == "first-link"), "invalid-native-diagnostic")
            if link is not None:
                need(isinstance(link, dict) and set(link) == {"path", "target", "raw_target_sha256", "relative"}
                    and text(link["path"]) and text(link["target"])
                    and isinstance(link["raw_target_sha256"], str) and digest(link["raw_target_sha256"])
                    and type(link["relative"]) is bool, "invalid-native-diagnostic")
        if "file" in value:
            need(isinstance(value["file"], dict) and "type" not in value["file"], "invalid-native-diagnostic")
            validate_diagnostic(value["file"])
        return value
    need(isinstance(value, dict) and set(value) == {"path", "file_bytes", "header_sha256", "fat_slices"},
         "invalid-native-diagnostic")
    need(isinstance(value["path"], str) and 0 < len(value["path"]) <= 512
         and not any(ord(character) < 32 for character in value["path"]), "invalid-native-diagnostic")
    need(type(value["file_bytes"]) is int and 0 <= value["file_bytes"] < 2 ** 63
         and isinstance(value["header_sha256"], str)
         and re.fullmatch(r"[0-9a-f]{64}", value["header_sha256"]), "invalid-native-diagnostic")
    need(isinstance(value["fat_slices"], list) and len(value["fat_slices"]) <= 33,
         "invalid-native-diagnostic")
    for item in value["fat_slices"]:
        need(isinstance(item, dict) and set(item) == {"cpu", "subtype", "offset", "bytes", "alignment", "hidden"}
             and type(item["hidden"]) is bool and all(type(item[key]) is int and 0 <= item[key] < 2 ** 64
                 for key in ("cpu", "subtype", "offset", "bytes", "alignment")), "invalid-native-diagnostic")
    return value


def macho(path):
    """Cover every supported ARM64 variant, rather than guess launch/load grading."""
    with path.open("rb") as stream:
        header = stream.read(32)
        if len(header) < 4 or header[:4] not in _MACHO_MAGICS:
            return None
        # Fast-path thin nonloadable Mach-O files (e.g. .o objects) without stat/sha256 overhead.
        if header[:4] == b"\xcf\xfa\xed\xfe" and len(header) == 32:
            if struct.unpack_from("<I", header, 12)[0] in NONLOADABLE_KINDS:
                return None
        state = {"bytes": header, "file_bytes": 0, "fat_slices": []}
        try:
            return _macho(path, stream, header, state)
        except UnsupportedRuntime as error:
            diagnostic = {
                "path": str(path)[:512], "file_bytes": state["file_bytes"],
                "header_sha256": hashlib.sha256(state["bytes"]).hexdigest(),
                "fat_slices": state["fat_slices"],
            }
            error.diagnostic = validate_diagnostic(diagnostic)
            raise


def _macho(path, stream, header, state):
    try:
        size = os.fstat(stream.fileno()).st_size
    except (AttributeError, OSError):
        size = path.stat().st_size
    state["file_bytes"] = size
    slices = []
    if header[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        wide = header[:4] == b"\xca\xfe\xba\xbf"
        need(len(header) >= 8, "truncated-fat-header")
        count = struct.unpack_from(">I", header, 4)[0]
        need(0 < count <= 32, "fat-architecture-budget")
        stream.seek(8)
        entry_size = 32 if wide else 20
        table_end = 8 + count * entry_size
        encoded = header[:8]
        for _ in range(count):
            data = stream.read(entry_size)
            need(len(data) == entry_size, "truncated-fat-table")
            encoded += data
            cpu, subtype = struct.unpack_from(">II", data)
            offset, length = struct.unpack_from(">QQ" if wide else ">II", data, 8)
            alignment = struct.unpack_from(">I", data, 24 if wide else 16)[0]
            slices.append({"cpu":cpu, "subtype":subtype, "offset":offset, "bytes":length,
                           "alignment":alignment, "hidden":False})
            state["fat_slices"] = slices
            need(not wide or struct.unpack_from(">I", data, 28)[0] == 0, "invalid-fat-reserved-field")
        # Apple's Universal::forEachSlice recognizes exactly one legacy extra
        # generic ARM64 descriptor after a fat32 table. It must fit entirely
        # before every payload, and receives the same containment checks.
        if not wide and table_end + 20 <= size:
            extra = stream.read(20)
            if len(extra) == 20 and struct.unpack_from(">II", extra) == (ARM64, 0):
                cpu, subtype, offset, length, alignment = struct.unpack(">IIIII", extra)
                slices.append({"cpu":cpu, "subtype":subtype, "offset":offset, "bytes":length,
                               "alignment":alignment, "hidden":True})
                encoded += extra
                table_end += 20
        state["bytes"] = encoded
        need(len(slices) <= 32, "fat-architecture-budget")
        for item in slices:
            need(item["offset"] >= table_end and item["bytes"] >= 8
                 and item["offset"] + item["bytes"] <= size and item["alignment"] <= 63
                 and item["offset"] % (1 << item["alignment"]) == 0, "invalid-fat-slice")
        pairs = [(item["cpu"], (0x80000002 if not wide and item["subtype"] == 2 else item["subtype"])
                  if item["cpu"] == ARM64 else item["subtype"] & 0xFFFFFF) for item in slices]
        need(len(pairs) == len(set(pairs)), "duplicate-fat-architecture")
        ordered = sorted((item["offset"], item["offset"] + item["bytes"]) for item in slices)
        need(all(left[1] <= right[0] for left, right in zip(ordered, ordered[1:])),
             "overlapping-fat-slices")
    elif header[:4] in (b"\xbe\xba\xfe\xca", b"\xbf\xba\xfe\xca",
                        b"\xfe\xed\xfa\xcf", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xce"):
        raise UnsupportedRuntime("unsupported-macho-byte-order-or-width")
    elif header[:4] != b"\xcf\xfa\xed\xfe":
        return None
    else:
        slices = [{"offset":0, "bytes":size}]
    images, categories, kinds, command_total, count_total = [], set(), set(), 0, 0
    for item in slices:
        if item["offset"] == 0 and len(slices) == 1:
            slice_header = header[:min(32, item["bytes"])]
        else:
            stream.seek(item["offset"])
            slice_header = stream.read(min(32, item["bytes"]))
        if slice_header.startswith(b"!<arch>\n"):
            categories.add("archive")
            continue
        need(slice_header[:4] == b"\xcf\xfa\xed\xfe" and len(slice_header) == 32,
             "unsupported-or-truncated-fat-payload")
        _, cpu, subtype, kind, count, command_bytes, flags, _ = struct.unpack("<8I", slice_header)
        if "cpu" in item:
            historical_arm64e = (not wide and cpu == item["cpu"] == ARM64 and item["subtype"] == 2
                                 and subtype == 0x80000002)
            need((cpu, subtype) == (item["cpu"], item["subtype"]) or historical_arm64e,
                 "fat-header-architecture-mismatch")
        need(kind in LOADABLE_KINDS | NONLOADABLE_KINDS, "unsupported-macho-filetype")
        categories.add("nonloadable" if kind in NONLOADABLE_KINDS else "loadable")
        if kind in NONLOADABLE_KINDS:
            continue
        kinds.add(kind)
        need(count <= MAX_COMMANDS and command_bytes <= MAX_COMMAND_BYTES
             and 32 + command_bytes <= item["bytes"], "macho-load-command-budget")
        if cpu != ARM64:
            continue  # Another architecture's alternative in a fat file; never native ARM64 fallback.
        need(subtype in ARM64_SUBTYPES, "unsupported-arm64-subtype-abi")
        count_total += count
        command_total += command_bytes
        need(count_total <= MAX_COMMANDS and command_total <= MAX_COMMAND_BYTES, "macho-load-command-budget")
        data = stream.read(command_bytes)
        need(len(data) == command_bytes, "truncated-load-commands")
        images.append({"kind":kind, "subtype":subtype, **load_commands(data, count)})
    need(len(categories) == 1, "mixed-fat-payload-types")
    if categories != {"loadable"}:
        return None
    need(images, "loadable-file-has-no-arm64-slice")
    need(len(kinds) == 1 and len({image["subtype"] for image in images}) == len(images),
         "ambiguous-fat-arm64-variants")
    dependencies = {}
    for image in images:
        for dependency in image["dependencies"]:
            raw = dependency["path"]
            dependencies[raw] = dependencies.get(raw, True) and dependency["weak"]
    return {"kind":images[0]["kind"], "subtypes":sorted(image["subtype"] for image in images),
            "dependencies":[{"path":raw, "weak":weak} for raw, weak in sorted(dependencies.items())],
            "rpaths":sorted({raw for image in images for raw in image["rpaths"]}),
            "variants":sorted(images, key=lambda image: image["subtype"])}


def load_commands(data, count):
    dependencies, rpaths, cursor = [], [], 0
    for _ in range(count):
        need(cursor + 8 <= len(data), "truncated-load-command")
        command, length = struct.unpack_from("<II", data, cursor)
        need(length >= 8 and length % 8 == 0 and cursor + length <= len(data), "invalid-load-command")
        need(command not in (0x6, 0x10, 0x27), "unsupported-legacy-or-environment-load-command")
        need(not command & 0x80000000 or command in {
            0x80000018, 0x8000001C, 0x8000001F, 0x80000022, 0x80000023,
            0x80000028, 0x80000033, 0x80000034,
        }, "unknown-required-load-command")
        if command in LOADS or command in (0x8000001C, 0xE):
            minimum = 24 if command in LOADS else 12
            need(length >= minimum, "short-load-path-command")
            at = struct.unpack_from("<I", data, cursor + 8)[0]
            need(minimum <= at < length, "invalid-load-path-offset")
            raw = data[cursor + at:cursor + length]
            need(b"\0" in raw, "unterminated-load-path")
            try:
                value = raw.split(b"\0", 1)[0].decode("utf-8", errors="strict")
            except UnicodeDecodeError as error:
                raise UnsupportedRuntime("invalid-load-path-encoding") from error
            need(value and len(value) < 4096 and not any(c in value for c in "\\\r\n"),
                 "invalid-load-path")
            if command == 0x8000001C:
                rpaths.append(value)
            else:
                dependencies.append({"path": value, "weak": command == WEAK,
                                     **({"dylinker": True} if command == 0xE else {})})
        cursor += length
    need(cursor == len(data), "load-command-count-differs")
    return {"dependencies": dependencies, "rpaths": rpaths}


class SystemCache:
    """Fixed read-only Apple API calls against the already loaded process image.

    dyld_priv.h: bool _dyld_get_shared_cache_uuid(uuid_t);
    dyld.h: bool _dyld_shared_cache_contains_path(const char *).
    Missing symbols, no active cache or non-Darwin: no compatibility proof.
    """
    def __init__(self):
        need(platform.system() == "Darwin" and platform.machine() == "arm64", "native-platform-unavailable")
        try:
            library = ctypes.CDLL(None)
            query_uuid = library._dyld_get_shared_cache_uuid
            self._contains = library._dyld_shared_cache_contains_path
            query_uuid.argtypes = [ctypes.POINTER(ctypes.c_ubyte)]
            query_uuid.restype = ctypes.c_bool
            self._contains.argtypes = [ctypes.c_char_p]
            self._contains.restype = ctypes.c_bool
            value = (ctypes.c_ubyte * 16)()
            need(query_uuid(value) and any(value), "native-cache-unavailable")
            self.uuid = bytes(value).hex()
        except (AttributeError, OSError) as error:
            raise UnsupportedRuntime("native-cache-api-unavailable") from error

    def contains(self, path):
        # Data query only; never dlopen a path supplied by a Mach-O or manifest.
        return bool(self._contains(str(path).encode("utf-8")))


def swift_testing_helper(toolchain_usr, xcode):
    # SwiftPM 6.2.4 UserToolchain.getSwiftTestingHelper/getTool: the host SDK
    # has one toolset root, usr/bin, followed by its libexec/swift/pm sibling.
    for directory in (toolchain_usr / "bin", toolchain_usr / "libexec/swift/pm"):
        path = directory / "swiftpm-testing-helper"
        try:
            canonical = path.resolve(strict=True)
        except FileNotFoundError:
            continue
        need(canonical.is_relative_to(xcode), "native-swift-testing-helper-outside-selected-xcode")
        if canonical.is_file() and os.access(path, os.X_OK):
            return canonical
    raise UnsupportedRuntime("native-swift-testing-helper-unavailable")


class Host:
    def __init__(self, workspace, build, environment, capture, system=None, swift_command=None):
        self.budget = Budget()
        self.workspace = safe_absolute(str(workspace))
        self.logical_build = self.workspace / ".build"
        self.build = Path(build)
        validate_environment(environment)
        self.system = system if system is not None else SystemCache()
        self.cache_membership = {}
        self.developer = safe_absolute(environment.get("DEVELOPER_DIR", ""))
        need(self.developer.resolve(strict=True) == self.developer and self.developer.name == "Developer"
             and self.developer.parent.name == "Contents" and self.developer.parent.parent.suffix == ".app"
             and self.developer.parent.parent.parent == Path("/Applications"), "unsupported-developer-directory")
        self.xcode = self.developer.parent

        def output(arguments):
            self.budget.tick()
            result = capture(arguments, timeout=min(30, max(1, MAX_SECONDS - int(
                time.monotonic() - self.budget.started))))
            result.check_returncode()
            value = result.stdout.strip()
            need(value and len(value) < 4096 and "\0" not in value, "invalid-native-tool-output")
            return value

        tool_names = ("swift", "swift-build", "swift-package", "swift-frontend", "xctest")
        probe_commands = {
            **{name: ["/usr/bin/xcrun", *(["--sdk", "macosx"] if name == "xctest" else []), "--find", name]
               for name in tool_names},
            "sdk_path": ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path"],
            "sdk_platform_path": ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-platform-path"],
            "os_version": ["/usr/bin/sw_vers", "-productVersion"],
            "os_build": ["/usr/bin/sw_vers", "-buildVersion"],
            "xcode_version": ["/usr/bin/xcodebuild", "-version"],
            "sdk_version": ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"],
            "sdk_build": ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-build-version"],
        }
        parallel = bool(getattr(capture, "_thread_safe", False))
        pool = concurrent.futures.ThreadPoolExecutor(max_workers=6) if parallel else None
        try:
            if pool is not None:
                # Start all independent read-only probes together so slow xcodebuild overlaps
                # with xcrun/sw_vers probes and subsequent tool binary hashing.
                probe_futures = {key: pool.submit(output, args) for key, args in probe_commands.items()}
                probe_value = lambda key: probe_futures[key].result()
            else:
                probe_value = lambda key: output(probe_commands[key])

            self.tools = {}
            for name in tool_names:
                path = safe_absolute(probe_value(name))
                resolved_tool = path.resolve(strict=True)
                need(_is_under(str(resolved_tool), str(self.xcode)), "native-tool-outside-selected-xcode")
                self.tools[name] = resolved_tool
            command = swift_command or ["swift"]
            if len(command) != 1:
                raise ValueError("native-custom-swift-command-override")
            entrypoint = shutil.which(command[0], path=environment.get("PATH", ""))
            need(entrypoint is not None, "native-swift-entrypoint-unavailable")
            self.entrypoint = safe_absolute(entrypoint).resolve(strict=True)
            if self.entrypoint not in (Path("/usr/bin/swift"), self.tools["swift"]):
                raise ValueError("native-swift-entrypoint-outside-selected-toolchain")
            self.tools["swift-entrypoint"] = self.entrypoint
            toolchain_usr = self.tools["swift-build"].parent.parent
            helper = toolchain_usr / "libexec/swift/pm/swiftpm-xctest-helper"
            need(helper.is_file() and _is_under(str(helper.resolve(strict=True)), str(self.xcode)),
                 "native-xctest-helper-unavailable")
            self.tools["swiftpm-xctest-helper"] = helper.resolve(strict=True)
            self.tools["swiftpm-testing-helper"] = swift_testing_helper(toolchain_usr, self.xcode)
            manifest_library = toolchain_usr / "lib/swift/pm/ManifestAPI/libPackageDescription.dylib"
            need(manifest_library.is_file() and _is_under(str(manifest_library.resolve(strict=True)), str(self.xcode)),
                 "native-manifest-runtime-unavailable")
            self.tools["swiftpm-manifest-runtime"] = manifest_library.resolve(strict=True)
            configuration = toolchain_usr / "share/pm/config.json"
            configuration_path = None
            if configuration.exists():
                need(_is_under(str(configuration.resolve(strict=True)), str(self.xcode)),
                     "native-swiftpm-config-outside-selected-xcode")
                configuration_path = configuration

            # Overlap hashing of large tool binaries (e.g. swift-frontend) with xcodebuild -version.
            unique_tool_paths = sorted(set(self.tools.values()))
            tool_digest_futures = ({path: pool.submit(self.budget.digest, path) for path in unique_tool_paths}
                                   if pool is not None else None)
            config_future = (pool.submit(self.budget.digest, configuration_path)
                             if pool is not None and configuration_path is not None else None)

            sdk = safe_absolute(probe_value("sdk_path"))
            need(_is_under(str(sdk.resolve(strict=True)), str(self.developer)), "native-sdk-outside-selected-xcode")
            sdk = sdk.resolve(strict=True)
            settings = sdk / "SDKSettings.json"
            need(_is_under(str(settings.resolve(strict=True)), str(sdk)), "native-sdk-settings-outside-sdk")
            settings_future = pool.submit(self.budget.digest, settings) if pool is not None else None
            platform_developer = sdk.parent.parent
            platform_path = safe_absolute(probe_value("sdk_platform_path"))
            need(platform_path.resolve(strict=True) == platform_developer.parent,
                 "native-sdk-platform-layout-unavailable")
            # SwiftPM 6.2 TestingSupport + SwiftSDK.sdkPlatformPaths order. These
            # overrides belong only to test subprocesses, never the ordinary tools.
            self.test_framework_roots = (platform_developer / "Library/Frameworks",
                                         platform_developer / "Library/PrivateFrameworks")
            self.test_library_roots = (platform_developer / "usr/lib",)
            testing_frameworks = toolchain_usr.parent / "Library/Developer/Frameworks"
            testing_libraries = toolchain_usr / "lib/swift/macosx/testing"
            if (testing_frameworks / "Testing.framework").exists():
                testing_path = testing_frameworks
            else:
                testing_path = testing_libraries if testing_libraries.exists() else None
            if testing_path is not None:
                need(_is_under(str(testing_path.resolve(strict=True)), str(self.xcode)),
                     "native-testing-path-outside-selected-xcode")
                # Match SwiftPM's extension test exactly, including a directory
                # named Frameworks being a library-path override rather than .framework.
                if testing_path.suffix == ".framework":
                    self.test_framework_roots = (testing_path, *self.test_framework_roots)
                else:
                    self.test_library_roots = (testing_path, *self.test_library_roots)
            configuration_sha256 = (config_future.result() if config_future is not None
                                    else (self.budget.digest(configuration_path)
                                          if configuration_path is not None else None))
            sdk_settings_sha256 = (settings_future.result() if settings_future is not None
                                   else self.budget.digest(settings))
            if tool_digest_futures is not None:
                tool_digests = {path: tool_digest_futures[path].result() for path in unique_tool_paths}
            else:
                tool_digests = {path: self.budget.digest(path) for path in unique_tool_paths}
            self.context = {
                "schema": SCHEMA, "arch": "arm64", "os_version": probe_value("os_version"),
                "os_build": probe_value("os_build"), "developer_dir": str(self.developer),
                "xcode_version": probe_value("xcode_version"), "sdk_path": str(sdk),
                "sdk_version": probe_value("sdk_version"),
                "sdk_build": probe_value("sdk_build"),
                "sdk_settings_sha256": sdk_settings_sha256, "system_cache_uuid": self.system.uuid,
                "swiftpm_config_sha256": configuration_sha256,
                "test_framework_roots": [str(path) for path in self.test_framework_roots],
                "test_library_roots": [str(path) for path in self.test_library_roots],
                "developer_framework_roots": [str(path) for path in APPLE_RUNTIME_FRAMEWORKS],
                "apple_runtime_files": [str(path) for path in APPLE_RUNTIME_FILES],
                "framework_aliases": [framework_alias_record(*mapping) for mapping in APPLE_FRAMEWORK_ALIASES],
                "tools": {name: {"path": str(path), "sha256": tool_digests[path]}
                          for name, path in sorted(self.tools.items())},
            }
        finally:
            if pool is not None:
                pool.shutdown(wait=True)

    def path_policy(self, logical):
        """Source-defined routing; no candidate bytes or directory inventory are read."""
        logical = safe_absolute(str(logical))
        logical_str = str(logical)
        alias_record = None
        mapping = next((item for item in APPLE_FRAMEWORK_ALIASES if _is_under(logical_str, str(item[0]))), None)
        logical_build_str = str(self.logical_build)
        if _is_under(logical_str, logical_build_str):
            suffix = logical_str[len(logical_build_str):].lstrip("/")
            physical = self.build / suffix if suffix else self.build
            root, kind = self.build, "bundled"
        elif _is_under(logical_str, str(self.xcode)):
            physical, root, kind = logical, self.xcode, "xcode"
        elif mapping is not None:
            source, expected_raw, root = mapping
            self.budget.tick()
            need(source.parent.resolve(strict=True) == source.parent, "runtime-framework-alias-parent-noncanonical")
            need(stat.S_ISLNK(source.lstat().st_mode), "runtime-framework-alias-not-symlink")
            raw = os.readlink(source)
            need(len(os.fsencode(raw)) < 4096 and os.fsencode(raw) == os.fsencode(expected_raw),
                 "runtime-framework-alias-target-differs")
            need(posixpath.normpath(posixpath.join(str(source.parent), raw)) == str(root),
                 "runtime-framework-alias-target-differs")
            self.budget.tick()
            need(root in APPLE_RUNTIME_FRAMEWORKS, "noncanonical-developer-framework-root")
            suffix = logical_str[len(str(source)):].lstrip("/")
            physical, kind = (root / suffix if suffix else root), "developer-framework"
            alias_record = framework_alias_record(source, raw, root)
        elif (framework_root := next((root for root in APPLE_RUNTIME_FRAMEWORKS
                                      if _is_under(logical_str, str(root))), None)) is not None:
            root = framework_root
            physical, kind = logical, "developer-framework"
        elif logical in APPLE_RUNTIME_FILES:
            physical, root, kind = logical, logical.parent, "apple-runtime-file"
        elif logical == getattr(self, "entrypoint", None) == Path("/usr/bin/swift"):
            physical, root, kind = logical, Path("/usr/bin"), "system-swift-shim"
        else:
            system_root = next((root for root in SYSTEM_ROOTS if _is_under(logical_str, str(root))), None)
            need(system_root is not None, "runtime-path-outside-approved-roots")
            physical, root, kind = logical, system_root, "system-file"
        return physical, root, kind, alias_record

    def location(self, logical):
        physical, root, kind, alias_record = self.path_policy(logical)
        if kind == "developer-framework":
            need(root.resolve(strict=True) == root, "noncanonical-developer-framework-root")
        elif kind == "apple-runtime-file":
            need(root.resolve(strict=True) == root, "noncanonical-apple-runtime-file-parent")
        # Only the validated fixed alias may cross its source root. Other escapes reject.
        resolved = physical.resolve(strict=True)
        canonical_root = root.resolve(strict=True)
        if not _is_under(str(resolved), str(canonical_root)):
            failure = UnsupportedRuntime("runtime-symlink-escapes-root")
            failure.location = self.alias_metadata(logical, physical, root, resolved, canonical_root)
            raise failure
        if kind == "apple-runtime-file":
            need(resolved == physical, "noncanonical-apple-runtime-file")
        need(stat.S_ISREG(resolved.stat().st_mode), "runtime-path-is-not-regular")
        if kind == "bundled":
            resolved_str = str(resolved)
            build_canonical_str = str(self.build.resolve(strict=True))
            suffix = resolved_str[len(build_canonical_str):].lstrip("/")
            canonical = str(self.logical_build / suffix if suffix else self.logical_build)
        else:
            canonical = str(resolved)
        return physical, canonical, kind, alias_record

    def alias_metadata(self, logical, physical, root, resolved, canonical_root):
        """Failure data only: stop at the first source symlink, never inspect its target."""
        result = {"path":str(logical), "root":str(root), "canonical":str(resolved),
                  "root_canonical":str(canonical_root), "first_symlink":None, "status":"no-link"}
        prefix = root
        try:
            for index, part in enumerate(("", *physical.relative_to(root).parts)):
                self.budget.tick()
                if index >= MAX_ALIAS_COMPONENTS:
                    result["status"] = "budget"
                    break
                if part:
                    prefix /= part
                if not stat.S_ISLNK(prefix.lstat().st_mode):
                    continue
                raw = os.readlink(prefix)
                encoded = os.fsencode(raw)
                if len(encoded) >= 4096:
                    result["status"] = "budget"
                    break
                result["first_symlink"] = {
                    "path":str(prefix), "target":posixpath.normpath(posixpath.join(str(prefix.parent), raw)),
                    "raw_target_sha256":hashlib.sha256(encoded).hexdigest(), "relative":not raw.startswith("/")}
                result["status"] = "first-link"
                break
        except UnsupportedRuntime:
            result["status"] = "budget"
        except OSError:
            result["status"] = "metadata-unavailable"
        return result

    def cached(self, logical):
        # A cache answer must never bypass the fixed alias or its full-file identity.
        logical_str = str(logical)
        if any(_is_under(logical_str, str(source)) for source, _, _ in APPLE_FRAMEWORK_ALIASES):
            return False
        if not _is_under_any(logical_str, SYSTEM_ROOTS):
            return False
        return self.cache_contains(logical)

    def cache_contains(self, logical):
        """Exact fixed-API query, also used to prove an approved disk miss is absent."""
        if str(logical) in self.cache_membership:
            result = self.cache_membership[str(logical)]
            need(type(result) is bool, "native-cache-membership-unavailable")
            return result
        self.budget.queries += 1
        need(self.budget.queries <= MAX_QUERIES, "native-cache-query-budget")
        self.budget.tick()
        result = self.system.contains(logical)
        need(type(result) is bool, "native-cache-membership-unavailable")
        self.cache_membership[str(logical)] = result
        return result

    def prove_missing(self, logical):
        """ENOENT is optional absence only after containment and a negative cache query.

        A dangling/escaping alias, access/type failure, or cache-only external
        runtime is incomplete evidence. Do not open a missing or rejected target.
        """
        try:
            physical, root, kind, alias = self.path_policy(logical)
        except FileNotFoundError as error:
            # A missing source alias cannot prove its reviewed mapping.
            raise UnsupportedRuntime("runtime-missing-alias-unproven") from error
        self.budget.tick()
        need(len(physical.parts) <= MAX_ALIAS_COMPONENTS, "runtime-missing-path-budget")
        canonical_root = root.resolve(strict=False)
        need(canonical_root == root, "runtime-missing-root-noncanonical")
        canonical = physical.resolve(strict=False)
        self.budget.tick()
        root_str = str(root)
        need(_is_under(str(canonical), str(canonical_root)), "runtime-missing-symlink-escapes-root")
        if kind == "apple-runtime-file":
            need(canonical == physical, "noncanonical-apple-runtime-file")

        ancestor = physical
        for _index in range(MAX_ALIAS_COMPONENTS):
            self.budget.tick()
            try:
                ancestor.lstat()
            except FileNotFoundError as error:
                need(error.errno == errno.ENOENT and ancestor != ancestor.parent,
                     "runtime-missing-ancestor-unproven")
                ancestor = ancestor.parent
                continue
            need(ancestor != physical, "runtime-missing-candidate-changed")
            try:
                resolved = ancestor.resolve(strict=True)
            except FileNotFoundError as error:
                raise UnsupportedRuntime("runtime-missing-ancestor-unproven") from error
            # Existing ancestors within the root may use contained version links.
            # If the root itself is absent, its existing parent must be canonical.
            need(_is_under(str(resolved), root_str) if _is_under(str(ancestor), root_str) else resolved == ancestor,
                 "runtime-missing-ancestor-escapes-root")
            need(stat.S_ISDIR(resolved.stat().st_mode), "runtime-missing-ancestor-is-not-directory")
            break
        else:
            raise UnsupportedRuntime("runtime-missing-path-budget")
        try:
            physical.stat()
        except FileNotFoundError as error:
            need(error.errno == errno.ENOENT, "runtime-missing-candidate-unproven")
        else:
            raise UnsupportedRuntime("runtime-missing-candidate-changed")
        for path in dict.fromkeys((logical, canonical)):
            need(not self.cache_contains(path), "runtime-cache-only-dependency-unproven")
        if kind == "bundled":
            suffix = str(canonical)[len(root_str):].lstrip("/")
            canonical = self.logical_build / suffix if suffix else self.logical_build
        return {"path":str(logical), "canonical":str(canonical), "alias":alias, "cache_absent":True}

    def rpath_join(self, base, suffix):
        """Resolve NAME/../LEAF as filesystem components, never lexical cancellation.

        Only metadata within the same canonical policy root is inspected. A
        link target is walked before the following parent component. Every hop
        uses the existing shared deadline and 32-component bound.
        """
        need(rpath_suffix(suffix), "unsafe-rpath-dependency")
        raw = str(base / suffix)
        need(len(raw.encode("utf-8", errors="strict")) < 4096, "unsafe-rpath-dependency")
        physical, root, kind, alias = self.path_policy(base)
        need(kind in {"bundled", "xcode", "system-file", "developer-framework"},
             "runtime-rpath-directory-root-unavailable")
        self.budget.tick()
        need(root.resolve(strict=True) == root, "runtime-rpath-root-noncanonical")
        need(physical.is_relative_to(root), "runtime-rpath-prefix-escapes-root")

        def logical(path):
            return self.logical_build / path.relative_to(root) if kind == "bundled" else path

        proof = {"path":raw, "root":str(logical(root)), "hops":[], "canonical":None,
                 "missing":None, "cache_absent":[], "alias":alias}
        self.rpath_join_evidence = proof  # Failure diagnostics only; never host context or admission input.
        # The boolean marks components of a link target. A dangling link is
        # incomplete evidence, not a proved ordinary ENOENT candidate.
        pending = [(part, False) for part in (*physical.relative_to(root).parts, *suffix.split("/"))]
        current = root
        steps = 0
        while pending:
            self.budget.tick()
            steps += 1
            need(steps + len(pending) - 1 <= MAX_ALIAS_COMPONENTS, "runtime-rpath-component-budget")
            part, link_target = pending.pop(0)
            if part == "..":
                need(current != root, "runtime-rpath-parent-escapes-root")
                current = current.parent
                proof["hops"].append({"path":str(logical(current)), "kind":"parent", "raw_target_sha256":None})
                continue
            path = current / part
            try:
                info = path.lstat()
            except FileNotFoundError as error:
                need(error.errno == errno.ENOENT and not link_target, "runtime-rpath-missing-link-unproven")
                need(current.resolve(strict=True) == current and stat.S_ISDIR(current.stat().st_mode),
                     "runtime-rpath-missing-parent-unproven")
                # The second query is a conservative lexical cache lookup only,
                # never a claimed canonical result or a substitute disk read.
                tail = [item[0] for item in pending]
                query = Path(posixpath.normpath(str(path.joinpath(*tail))))
                need(query.is_relative_to(root), "runtime-rpath-parent-escapes-root")
                proof["missing"] = str(logical(path))
                proof["hops"].append({"path":str(logical(path)), "kind":"missing", "raw_target_sha256":None})
                for candidate in dict.fromkeys((Path(raw), logical(query))):
                    need(not self.cache_contains(candidate), "runtime-cache-only-dependency-unproven")
                    proof["cache_absent"].append(str(candidate))
                return None, proof
            if stat.S_ISLNK(info.st_mode):
                target = os.readlink(path)
                need(0 < len(os.fsencode(target)) < 4096
                     and not any(ord(character) < 32 or ord(character) == 127 or character == "\\" for character in target),
                     "runtime-rpath-link-unproven")
                try:
                    target.encode("utf-8", errors="strict")
                except UnicodeEncodeError as error:
                    raise UnsupportedRuntime("runtime-rpath-link-unproven") from error
                parts = PurePosixPath(target)
                proof["hops"].append({"path":str(logical(path)), "kind":"link",
                                      "raw_target_sha256":hashlib.sha256(os.fsencode(target)).hexdigest()})
                if parts.is_absolute():
                    need(parts.is_relative_to(root), "runtime-rpath-link-escapes-root")
                    extra = parts.relative_to(root).parts
                    current = root
                else:
                    extra = parts.parts
                pending = [(part, True) for part in extra] + pending
                continue
            need(stat.S_ISDIR(info.st_mode) if pending else stat.S_ISREG(info.st_mode),
                 "runtime-rpath-prefix-not-directory" if pending else "runtime-path-is-not-regular")
            proof["hops"].append({"path":str(logical(path)),
                                  "kind":"directory" if pending else "file", "raw_target_sha256":None})
            current = path
        need(stat.S_ISREG(current.stat().st_mode), "runtime-path-is-not-regular")
        proof["canonical"] = str(logical(current))
        return logical(current), proof

    def images(self):
        """All transferred loadable images, including tools and dependency helpers."""
        pending = [self.build]
        found = []
        build_str = str(self.build)
        logical_str = str(self.logical_build)
        canonical_build_str = str(self.build.resolve(strict=True))
        while pending:
            directory = pending.pop()
            with os.scandir(directory) as listing:
                children = sorted(listing, key=lambda item: item.name)
            for child in children:
                logical_path = Path(logical_str + child.path[len(build_str):])
                self.inspected_path = logical_path
                self.budget.tick()
                self.budget.scan_entries += 1
                need(self.budget.scan_entries <= MAX_SCAN_ENTRIES, "native-scan-entry-budget")
                info = child.stat(follow_symlinks=False)
                mode = info.st_mode
                if stat.S_ISDIR(mode):
                    pending.append(Path(child.path))
                elif stat.S_ISREG(mode):
                    image = macho(Path(child.path))
                    if image is not None:
                        found.append((logical_path, image))
                        need(len(found) <= MAX_IMAGES, "native-image-budget")
                else:
                    need(stat.S_ISLNK(mode)
                         and _is_under(str(Path(child.path).resolve(strict=True)), canonical_build_str),
                         "unsupported-or-escaping-build-entry")
        need(any(path.name.endswith("Tests") and ".xctest/" in str(path) for path, _ in found),
             "native-test-image-unavailable")
        return found

    def closure(self, *, include_build=True):
        collector = RuntimeClosure(self)
        try:
            return collector.collect(include_build=include_build)
        finally:
            self.closure_work = collector.work()


class RuntimeClosure:
    """Declared native dependency graph; ordered per launch, never a global rpath union.

    Loader.cpp's requestor-to-ancestor stack and DyldProcessConfig.cpp's test
    override order are the supported subset. Unknown fallback/load-order choices
    remain incomplete evidence. See the native compatibility engineering spec.
    """
    def __init__(self, host):
        self.host = host
        self.images, self.entries = {}, {}
        self.covered = set()
        self.edge_keys = {}
        self.edge_count = 0
        self.attempted_edges = self.memo_hits = self.memo_misses = self.processes = 0
        self.loader_key = None
        self._labels = {}
        self._location_cache = {}
        self._missing_cache = {}
        self._state_args = None
        self._raw_rpaths = []
        self._raw_candidates = []
        self._raw_truncated = False
        self.diagnostic = {"type":"resolver", "loader":"<inventory>", "install_name":None,
                           "executable":None, "mode":"audit", "chain":[], "rpaths":[],
                           "candidates":[], "truncated":False}

    def work(self):
        return {"images":len(self.images), "attempted_edges":self.attempted_edges,
                "resolved_edges":self.edge_count, "memo_hits":self.memo_hits,
                "memo_misses":self.memo_misses, "processes":self.processes}

    def label(self, value):
        if value is None:
            return None
        raw = str(value)
        # Each edge repeats its entire loader chain. Only the diagnostic text
        # is reusable here, and the staging roots are local to this collection.
        if raw in self._labels:
            return self._labels[raw]
        label = self._render_label(raw)
        if len(self._labels) < MAX_CACHED_LABELS and len(raw) < 4096:
            self._labels[raw] = label
        return label

    def _render_label(self, raw):
        if raw.startswith("/"):
            norm = posixpath.normpath(raw)
            for root, token in ((self.host.logical_build, "<build>"), (self.host.build, "<build>"),
                                (self.host.xcode, "<xcode>")):
                root_str = str(root)
                if _is_under(norm, root_str):
                    suffix = norm[len(root_str):].lstrip("/")
                    raw = token + "/" + (suffix or ".")
                    break
            else:
                if not (_is_under_any(norm, SYSTEM_ROOTS) or _is_under_any(norm, APPLE_RUNTIME_FRAMEWORKS)
                        or Path(norm) in APPLE_RUNTIME_FILES or norm == "/usr/bin/swift"):
                    raw = "<outside-approved-roots:" + hashlib.sha256(raw.encode("utf-8", "surrogatepass")).hexdigest() + ">"
        elif not raw.startswith(("@rpath/", "@loader_path", "@executable_path", "<")):
            raw = "<unsupported-path:" + hashlib.sha256(raw.encode("utf-8", "surrogatepass")).hexdigest() + ">"
        return raw.encode("unicode_escape").decode("ascii")[:512]

    def _note_raw(self, target, value):
        if len(target) < MAX_DIAGNOSTIC_ITEMS:
            target.append(value)
        else:
            self._raw_truncated = True

    def join_label(self, raw):
        path = Path(raw)
        # Unlike label(), preserve the observed internal parent in raw joins.
        suffix = self.label("@rpath/" + "/".join(path.parts[-3:]))[len("@rpath/"):]
        return (self.label(path.parents[2]) + "/" + suffix)[:512]

    def state(self, key, executable=None, mode="audit", chain=(), raw=None):
        self.loader_key = key
        self.host.rpath_join_evidence = None
        self._state_args = (key, executable, mode, chain, raw)
        self._raw_rpaths = []
        self._raw_candidates = []
        self._raw_truncated = len(chain) > MAX_DIAGNOSTIC_ITEMS

    def _materialize_diagnostic(self):
        if self._state_args is None:
            return
        key, executable, mode, chain, raw = self._state_args
        rpaths = [
            {"loader":self.label(loader), "raw":self.label(rpath), "expanded":self.label(expanded)}
            for loader, rpath, expanded in self._raw_rpaths
        ]
        candidates = [
            {"path":self.join_label(logical) if joined else self.label(logical),
             "canonical":self.label(canonical), "kind":kind, "sha256":digest}
            for logical, joined, canonical, kind, digest in self._raw_candidates
        ]
        self.diagnostic = {
            "type":"resolver", "loader":self.label(key), "install_name":self.label(raw),
            "executable":self.label(executable), "mode":mode,
            "chain":[{"path":self.label(path), "subtype":variant["subtype"]}
                     for path, variant in chain[:MAX_DIAGNOSTIC_ITEMS]],
            "rpaths":rpaths, "candidates":candidates, "truncated":self._raw_truncated,
        }

    def unapproved_declarations(self):
        """Data-only inventory of already parsed/hashed images; no target resolution or I/O.

        These literal imports may be satisfied by overrides. They are neither
        missing-dependency proof nor authority to inspect an unapproved target.
        """
        items, seen = [], set()
        inspected = 0
        recent = list(reversed(self.images))
        framework_keys = [key for key in recent if _is_under_any(key, APPLE_RUNTIME_FRAMEWORKS)]
        try:
            for key in dict.fromkeys([self.loader_key, *framework_keys, *recent]):
                if key not in self.images:
                    continue
                for variant in self.images[key]["variants"]:
                    for dependency in variant["dependencies"]:
                        self.host.budget.tick()
                        inspected += 1
                        if inspected > MAX_DECLARATION_INSPECTIONS:
                            self.diagnostic["truncated"] = True
                            return items
                        raw = dependency["path"]
                        if not raw.startswith("/") or self.permitted(Path(posixpath.normpath(raw))):
                            continue
                        identity = (key, variant["subtype"], raw, dependency["weak"],
                                    dependency.get("dylinker", False))
                        if identity in seen:
                            continue
                        if len(items) == MAX_DIAGNOSTIC_ITEMS:
                            self.diagnostic["truncated"] = True
                            return items
                        seen.add(identity)
                        items.append({"loader":self.label(key), "loader_sha256":self.entries[key]["sha256"],
                                      "subtype":variant["subtype"], "install_name":self.label(raw),
                                      "weak":dependency["weak"], "dylinker":dependency.get("dylinker", False)})
        except UnsupportedRuntime:
            # A depleted shared time budget cannot replace the actual failure.
            self.diagnostic["truncated"] = True
        return items

    def permitted(self, path):
        path_str = str(path)
        if _is_under(path_str, str(self.host.logical_build)) or _is_under(path_str, str(self.host.xcode)):
            return True
        if _is_under_any(path_str, SYSTEM_ROOTS) or _is_under_any(path_str, APPLE_RUNTIME_FRAMEWORKS):
            return True
        return path in APPLE_RUNTIME_FILES or path == getattr(self.host, "entrypoint", None)

    def add(self, logical, image=None, candidate=None, *, use_location_cache=True):
        if candidate is None:
            candidate = [logical, False, None, "uninspected", None]
            self._note_raw(self._raw_candidates, candidate)
        self.host.budget.tick()
        need(self.permitted(logical), "runtime-path-outside-approved-roots")
        if self.host.cached(logical):
            key = str(logical)
            self.entries[key] = {"kind":"system-cache"}
            candidate[2], candidate[3] = key, "system-cache"
            return key
        logical_key = str(logical)
        cached_location = self._location_cache.get(logical_key) if use_location_cache else None
        if cached_location is not None:
            physical, key, kind, alias = cached_location
        else:
            try:
                physical, key, kind, alias = self.host.location(logical)
            except UnsupportedRuntime as error:
                if hasattr(error, "location"):
                    candidate[2] = error.location["canonical"]
                raise
            if use_location_cache:
                self._location_cache[logical_key] = (physical, key, kind, alias)
        candidate[2], candidate[3] = key, kind
        if key not in self.entries:
            need(len(self.images) < MAX_IMAGES, "native-image-budget")
            digest = self.host.budget.digest(physical)
            candidate[4] = digest
            image = image if image is not None else macho(physical)
            need(image is not None, "runtime-dependency-is-not-supported-macho")
            self.entries[key] = {"kind":kind, "sha256":digest, "subtypes":image["subtypes"]}
            self.images[key] = image
        candidate[4] = self.entries[key].get("sha256")
        if alias is not None:
            aliases = self.entries[key].setdefault("aliases", [])
            if alias not in aliases:
                aliases.append(alias)
                aliases.sort(key=lambda item: item["source"])
        return key

    def expanded(self, raw, loader, executable):
        if raw == "@loader_path" or raw.startswith("@loader_path/"):
            value = posixpath.dirname(loader) + raw[len("@loader_path"):]
        elif raw == "@executable_path" or raw.startswith("@executable_path/"):
            need(executable is not None, "runtime-executable-context-unavailable")
            value = posixpath.dirname(executable) + raw[len("@executable_path"):]
        elif raw.startswith("/"):
            value = raw
            if Path(posixpath.normpath(raw)) in APPLE_RUNTIME_FILES:
                safe_absolute(raw)  # The exact file grants no alternate absolute spelling.
        else:
            raise UnsupportedRuntime("unsupported-runtime-path-token")
        return safe_absolute(posixpath.normpath(value))

    def candidates(self, dependency, chain, executable, mode, usage=None):
        raw = dependency["path"]
        if raw.startswith("@rpath/"):
            suffix = raw[len("@rpath/"):]
            rpath_suffix(suffix)
        else:
            # Validate even if a test override could otherwise satisfy the leaf.
            self.expanded(raw, chain[0][0], executable)
        # Apple only treats the last .framework component as a framework when
        # its name equals the leaf; nested Libraries/foo.dylib uses library paths.
        partial = None
        at = raw.rfind(".framework/")
        if at >= 0:
            start = raw.rfind("/", 0, at) + 1
            if raw[start:at] == raw.rsplit("/", 1)[-1]:
                partial = raw[start:]
        if mode == "swiftpm-test" and not dependency.get("dylinker"):
            roots = self.host.test_framework_roots if partial else self.host.test_library_roots
            suffix = partial or raw.rsplit("/", 1)[-1]
            need(suffix and suffix not in {".", ".."}, "unsafe-runtime-override-suffix")
            for root in roots:
                yield root / suffix
        if raw.startswith("@rpath/"):
            suffix = raw[len("@rpath/"):]
            # This generator stops at the first chosen candidate. Unused later
            # rpaths (including old compiler paths) never cause filesystem probes.
            for index, (loader, variant) in enumerate(chain):
                for rpath in variant["rpaths"]:
                    item = [loader, rpath, None]
                    self._note_raw(self._raw_rpaths, item)
                    root = self.expanded(rpath, loader, executable)
                    item[2] = root
                    need(self.permitted(root), "unsupported-required-rpath")
                    if usage is not None:
                        root_str = str(root)
                        usage["roots"].append(root_str)
                        if index:
                            usage["inherited"].append(root_str)
                    yield root / suffix
        else:
            yield self.expanded(raw, chain[0][0], executable)

    def resolve(self, dependency, chain, executable, mode, bindings):
        key = chain[0][0]
        raw = dependency["path"]
        self.state(key, executable, mode, chain, raw)
        selected = None
        absences = []
        usage = {"roots":[], "inherited":[], "exhausted":False, "joins":[]}
        for index, logical in enumerate(self.candidates(dependency, chain, executable, mode, usage)):
            need(index < MAX_CANDIDATES, "native-resolution-candidate-budget")
            logical_str = str(logical)
            joined = "/../" in logical_str or logical_str.endswith("/..")
            base = logical.parents[2] if joined else None
            candidate = [logical, joined, None, "uninspected", None]
            self._note_raw(self._raw_candidates, candidate)
            if joined:
                logical, proof = self.host.rpath_join(base, raw[len("@rpath/"):])
                usage["joins"].append(proof)
                if logical is None:
                    absences.append({"rpath_join":proof})
                    candidate[3] = "missing"
                    continue
            elif logical_str in self._missing_cache:
                self.host.budget.tick()
                absences.append(self._missing_cache[logical_str])
                candidate[3] = "missing"
                continue
            try:
                selected = self.add(logical, candidate=candidate, use_location_cache=not joined)
            except FileNotFoundError:
                absence = self.host.prove_missing(logical)
                if not joined:
                    self._missing_cache[logical_str] = absence
                absences.append(absence)
                candidate[3] = "missing"
                continue
            if joined:
                need(selected == proof["canonical"], "runtime-rpath-candidate-changed")
            break
        need(selected is not None or dependency["weak"], "unresolved-runtime-dependency")
        # Already-loaded @rpath names can bind before a new search. Rather than
        # guess cross-chain load order, require every search in this launch to
        # agree on the canonical image. Separate launches never share bindings.
        if raw.startswith("@rpath/") and raw in bindings and bindings[raw]["target"] != selected:
            prior = bindings[raw]
            previous = prior["target"]
            self._raw_truncated |= prior["truncated"]
            for item in prior["rpaths"]:
                self._note_raw(self._raw_rpaths, item)
            if previous is not None:
                entry = self.entries[previous]
                self._note_raw(self._raw_candidates, [previous, False, previous, entry["kind"], entry.get("sha256")])
            raise UnsupportedRuntime("runtime-binding-order-unproven")
        if raw.startswith("@rpath/"):
            bindings[raw] = {"target":selected, "rpaths":[tuple(item) for item in self._raw_rpaths],
                             "truncated":self._raw_truncated}
            usage["exhausted"] = selected is None
        return selected, absences, usage

    def inherited_matches(self, requirement, ancestors, executable):
        """Compare only the consulted prefix; never expand an unused suffix."""
        prefix, at = requirement["prefix"], 0
        for loader, variant in ancestors:
            for raw in variant["rpaths"]:
                self.host.budget.tick()
                if at == len(prefix):
                    return not requirement["exhausted"]
                try:
                    expanded = self.expanded(raw, loader, executable)
                except UnsupportedRuntime:
                    return False  # A real visit determines whether this input is needed.
                if str(expanded) != prefix[at]:
                    return False
                at += 1
        return at == len(prefix)

    @staticmethod
    def merge_requirement(result, prefix, exhausted, reached=(), height=0):
        prefix = tuple(prefix)
        prior = result["prefix"]
        need(prefix[:len(prior)] == prior or prior[:len(prefix)] == prefix,
             "inconsistent-native-rpath-requirement")
        if len(prefix) > len(prior):
            result["prefix"] = prefix
        result["exhausted"] |= exhausted
        result["reached"].update(reached)
        result["height"] = max(result["height"], height)

    def walk(self, key, ancestors, executable, mode, bindings, memo, process, variant=None):
        self.host.budget.tick()
        result = {"prefix":(), "exhausted":False, "reached":set(), "height":0}
        if key not in self.images:
            return result  # The matching cache UUID covers its internal closure.
        ancestor_ids = frozenset((path, item["subtype"]) for path, item in ancestors)
        for current in [variant] if variant is not None else self.images[key]["variants"]:
            self.state(key, executable, mode, ancestors)
            identity = (key, current["subtype"])
            result["reached"].add(identity)  # Include blocked cycle calls in the reuse support.
            if identity in ancestor_ids:
                continue
            chain = ((key, current), *ancestors)
            self.state(key, executable, mode, chain)
            need(len(chain) <= MAX_CHAIN, "native-loader-chain-budget")
            reuse = None
            for entry in memo.get(identity, ()):
                self.host.budget.tick()
                if (ancestor_ids & entry["reached"] == entry["blocked"]
                        and len(ancestors) + entry["height"] <= MAX_CHAIN
                        and self.inherited_matches(entry, ancestors, executable)):
                    reuse = entry
                    break
            if reuse is not None:
                self.memo_hits += 1
                self.merge_requirement(result, reuse["prefix"], reuse["exhausted"],
                                       reuse["reached"], reuse["height"])
                continue
            self.memo_misses += 1
            need(self.memo_misses <= MAX_CONTEXTS, "native-loader-context-budget")
            self.covered.add(key)
            completed = {"prefix":(), "exhausted":False, "reached":{identity}, "height":1}
            for dependency in current["dependencies"]:
                self.attempted_edges += 1
                target, absences, usage = self.resolve(dependency, chain, executable, mode, bindings)
                self.edge_count += 1
                need(self.edge_count <= MAX_EDGES, "native-runtime-edge-budget")
                self.merge_requirement(completed, usage["inherited"], usage["exhausted"])
                edge = {"install_name":dependency["path"], "weak":dependency["weak"],
                        "targets":[] if target is None else [target],
                        "context":{"executable":executable, "mode":mode,
                                   "process":process, "subtype":current["subtype"], "rpaths":usage["roots"]}}
                if target is None:
                    edge["absence"] = absences
                if usage["joins"]:
                    edge["rpath_joins"] = usage["joins"]
                encoded = json.dumps(edge, sort_keys=True)
                bucket = self.edge_keys.setdefault(key, {})
                if encoded not in bucket:
                    bucket[encoded] = edge
                if target is not None:
                    child = self.walk(target, chain, executable, mode, bindings, memo, process)
                    # Child requirements start with this frame's own rpaths.
                    # Their remaining suffix is relative to our external ancestors.
                    own = len(current["rpaths"])
                    need(not child["exhausted"] or len(child["prefix"]) >= own,
                         "inconsistent-native-rpath-requirement")
                    self.merge_requirement(completed, child["prefix"][own:], child["exhausted"],
                                           child["reached"], 1 + child["height"])
            completed["reached"] = frozenset(completed["reached"])
            completed["blocked"] = ancestor_ids & completed["reached"]
            # Only completed success enters this process's memo. Its binding
            # constraints remain enforced in the SAME monotone binding map.
            memo.setdefault(identity, []).append(completed)
            self.merge_requirement(result, completed["prefix"], completed["exhausted"],
                                   completed["reached"], completed["height"])
        return result

    def launch(self, key, executable, mode, variant, test=None):
        self.processes += 1
        process = {"root":key, "subtype":variant["subtype"], "test_bundle":test}
        bindings, memo = {}, {}
        self.walk(key, (), executable, mode, bindings, memo, process, variant)
        if test is not None:
            self.walk(test, ((key, variant),), executable, mode, bindings, memo, process)

    def collect(self, *, include_build):
        try:
            pending = self.host.images() if include_build else []
            bundled = set()
            for logical, image in pending:
                self.state(logical)
                bundled.add(self.add(logical, image))
            tools = {}
            for name, path in sorted(self.host.tools.items()):
                self.state(path)
                tools[name] = self.add(path)
            need(self.images, "native-runtime-images-unavailable")
            tests = sorted(key for key in bundled if self.images[key]["kind"] == 8
                           and ".xctest/" in key and Path(key).name.endswith("Tests"))
            test_launchers = {tools[name] for name in TEST_LAUNCHERS if name in tools}
            need(not tests or len(test_launchers) == len(TEST_LAUNCHERS), "native-test-launch-context-unavailable")
            roots = sorted(key for key, image in self.images.items() if image["kind"] in (2, 7))
            for key in roots:
                # SwiftPM constructs the test environment for all three native
                # launchers. A plain launch is not part of this harness path.
                modes = (("swiftpm-test",) if key in test_launchers else
                         ("plain", "swiftpm-test") if key in bundled else ("plain",))
                for mode in modes:
                    for variant in self.images[key]["variants"]:
                        self.launch(key, key, mode, variant)
                        if key in test_launchers and mode == "swiftpm-test":
                            for test in tests:
                                # SwiftPM starts a separate process for each bundle.
                                self.launch(key, key, mode, variant, test)
            # Audit every remaining loadable image too, including unreferenced
            # dependency SDK tools/libraries. No invented parent search paths.
            for key in sorted(self.images):
                if key not in self.covered:
                    for variant in self.images[key]["variants"]:
                        self.launch(key, None, "audit", variant)
            fingerprint = {
                "schema":SCHEMA, "context":self.host.context, "entries":dict(sorted(self.entries.items())),
                "edges":{key:[edge for _, edge in sorted(items.items())]
                         for key, items in sorted(self.edge_keys.items())},
            }
            self.host.budget.tick()
            return fingerprint
        except (UnsupportedRuntime, OSError) as error:
            self._materialize_diagnostic()
            if self.diagnostic["loader"] == "<inventory>" and hasattr(self.host, "inspected_path"):
                self.state(self.host.inspected_path)
                self._materialize_diagnostic()
            if isinstance(error, OSError):
                failure = UnsupportedRuntime("native-runtime-file-unavailable")
            else:
                failure = error
            file_diagnostic = getattr(error, "diagnostic", None)
            if file_diagnostic is not None and "type" not in file_diagnostic:
                self.diagnostic["file"] = {**file_diagnostic, "path":self.label(file_diagnostic["path"])}
            location = getattr(error, "location", None)
            if location is not None:
                detail = {key:self.label(location[key]) for key in ("path", "root", "canonical", "root_canonical")}
                detail.update(status=location["status"], first_symlink=None)
                if location["first_symlink"] is not None:
                    link = location["first_symlink"]
                    detail["first_symlink"] = {**link, "path":self.label(link["path"]), "target":self.label(link["target"])}
                self.diagnostic["location"] = detail
                self.diagnostic["truncated"] |= location["status"] == "budget"
            join = getattr(self.host, "rpath_join_evidence", None)
            if join is not None:
                self.diagnostic["rpath_join"] = {
                    "path":self.join_label(join["path"]), "root":self.label(join["root"]),
                    "canonical":self.label(join["canonical"]), "missing":self.label(join["missing"]),
                    "hops":[{**hop, "path":self.label(hop["path"])} for hop in join["hops"]],
                    "cache_absent":[self.join_label(path) if ".." in Path(path).parts else self.label(path)
                                    for path in join["cache_absent"]]}
            self.diagnostic["unapproved_declarations"] = self.unapproved_declarations()
            self.diagnostic["work"] = self.work()
            failure.diagnostic = validate_diagnostic(self.diagnostic)
            raise failure from (error if failure is not error else None)


def same_native_fingerprint(producer, worker):
    """Complete byte/data equality only. No image-pair allowlist or partial proof."""
    need(isinstance(producer, dict) and isinstance(worker, dict)
         and set(producer) == {"schema", "context", "entries", "edges"}
         and set(worker) == set(producer) and producer["schema"] == worker["schema"] == SCHEMA,
         "incomplete-native-fingerprint")
    need(producer == worker, "native-runtime-fingerprint-differs")
