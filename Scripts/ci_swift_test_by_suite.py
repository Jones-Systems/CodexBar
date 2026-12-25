#!/usr/bin/env python3
"""Run SwiftPM tests in suite shards so CI cannot hang inside one aggregate run."""

from __future__ import annotations

import argparse
import build_jobs
import workspace_attest
import ci_swift_test_artifact as build_artifact
import ci_swift_test_campaign as campaign
import test_profiles
import ctypes
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import shutil
import subprocess
import sys
import tempfile
import time
from collections.abc import Iterable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field


SCRATCH_PARENT_KEY = "CODEXBAR_TEST_SCRATCH_PARENT"
WORKSPACE_ROOT_KEY = "CODEXBAR_TEST_WORKSPACE_ROOT"
# Written by Sources/CodexBarCore/TestLiveAccess.swift when a test asks a real website or starts an installed tool.
REFUSED_LIVE_ACCESS_LOG = "refused-live-access.log"
_scratch_cleanup_safe = True
_campaign: campaign.Capture | None = None
CANCELLATION_SIGNALS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)
DIAGNOSTIC_SECONDS = 30
EVENT_STREAM_OPTION = "--event-stream-output-path"


def canonical_directory(raw: str | None, key: str) -> Path:
    if not raw or any(character in raw for character in ("\n", "\r", "\0")):
        raise ValueError(f"Missing or invalid {key}")
    path = Path(raw)
    if (not path.is_absolute() or ".." in path.parts or str(path) != raw
            or path.resolve(strict=True) != path or not path.is_dir()):
        raise ValueError(f"{key} must be an existing canonical directory")
    return path


def fixture_scratch_parent(environment: dict[str, str]) -> Path:
    workspace = canonical_directory(environment.get(WORKSPACE_ROOT_KEY), WORKSPACE_ROOT_KEY)
    parent = canonical_directory(environment.get(SCRATCH_PARENT_KEY), SCRATCH_PARENT_KEY)
    if workspace not in parent.parents:
        raise ValueError("CODEXBAR_TEST_SCRATCH_PARENT must be strictly inside the workspace")
    return parent


class FixtureScratchParent:
    def __init__(self):
        self.path: Path | None = None
        self.identity: tuple[int, int] | None = None
        self.owned = False
        self.earlier_refusals = 0
        self.previous = {key: os.environ.get(key) for key in (SCRATCH_PARENT_KEY, WORKSPACE_ROOT_KEY, "TMPDIR")}

    def prepare(self) -> None:
        workspace = Path(__file__).resolve().parent.parent
        supplied_workspace = os.environ.get(WORKSPACE_ROOT_KEY)
        if supplied_workspace is not None and canonical_directory(supplied_workspace, WORKSPACE_ROOT_KEY) != workspace:
            raise ValueError("CODEXBAR_TEST_WORKSPACE_ROOT must identify this runner's workspace")
        os.environ[WORKSPACE_ROOT_KEY] = str(workspace)
        if SCRATCH_PARENT_KEY in os.environ:
            self.path = fixture_scratch_parent(dict(os.environ))
        else:
            self.path = Path(tempfile.mkdtemp(prefix=".test-fixtures-", dir=workspace))
            self.owned = True
            info = self.path.stat()
            self.identity = (info.st_dev, info.st_ino)
            os.environ[SCRATCH_PARENT_KEY] = str(self.path)
        os.environ["TMPDIR"] = str(self.path)
        self.earlier_refusals = len(self.new_refusals())
        print(f"Fixture scratch parent ({'owned' if self.owned else 'borrowed'}): {self.path}", file=sys.stderr, flush=True)
        if _campaign is not None:
            _campaign.check_fixture(self.path)
            info = self.path.stat()
            emit_evidence("fixture-prepared", path=str(self.path), identity=[info.st_dev, info.st_ino], owned=self.owned)

    def new_refusals(self) -> list[str]:
        """What this run's tests tried to reach outside this computer, or tried to start."""
        log = self.path / REFUSED_LIVE_ACCESS_LOG if self.path is not None else None
        if log is None or not log.is_file():
            return []
        return log.read_text(errors="replace").splitlines()[self.earlier_refusals:]

    def cleanup(self) -> None:
        try:
            if self.path is None:
                return
            if not _scratch_cleanup_safe:
                raise RuntimeError(f"Preserving fixture scratch parent; process drain is unproved: {self.path}")
            if not self.owned:
                return
            info = self.path.lstat()
            if (self.path.is_symlink() or not self.path.is_dir()
                    or (info.st_dev, info.st_ino) != self.identity
                    or self.path.resolve(strict=True) != self.path):
                raise RuntimeError(f"Preserving fixture scratch parent; directory identity changed: {self.path}")
            shutil.rmtree(self.path)
            if os.path.lexists(self.path):
                raise RuntimeError(f"Fixture scratch parent cleanup failed: {self.path}")
            print(f"Fixture scratch parent removed and absence verified: {self.path}", file=sys.stderr, flush=True)
            if _campaign is not None:
                emit_evidence("fixture-removed", path=str(self.path), identity=list(self.identity))
        finally:
            for key, value in self.previous.items():
                if value is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = value


class CommandDrainError(RuntimeError):
    def __init__(self, message: str, returncode: int):
        super().__init__(message)
        self.returncode = returncode


def cancellation_exit(signum, _frame):
    raise SystemExit(128 + signum)


@dataclass(frozen=True)
class TestSelection:
    name: str
    filter_pattern: str
    suite_name: str | None = None


@dataclass
class RunStats:
    test_ids: list[str] = field(default_factory=list)
    discovered_tests: int = 0
    discovery_manifest_sha256: str = ""
    selected_manifest_sha256: str = ""
    discovered_selections: int = 0
    selected_selections: int = 0
    selected_groups: int = 0
    selected_processes: int = 0
    group_size: int = 0
    groups_per_process: int = 1
    shard_index: int | None = None
    shard_count: int | None = None
    build_seconds: float = 0
    artifact_seconds: float = 0
    discovery_seconds: float = 0
    execution_seconds: float = 0
    total_seconds: float = 0
    first_pass_successful_groups: int = 0
    first_pass_failed_groups: int = 0
    full_group_retries: int = 0
    timed_out_groups: int = 0
    recovered_groups: int = 0
    isolated_selection_retries: int = 0

    def summary_rows(self) -> list[tuple[str, str]]:
        shard = "none"
        if self.shard_index is not None and self.shard_count is not None:
            shard = f"{self.shard_index + 1}/{self.shard_count}"
        return [
            ("Shard", shard),
            ("Group size", str(self.group_size)),
            ("Groups per process", str(self.groups_per_process)),
            ("Discovered test identities", str(self.discovered_tests)),
            ("Discovery manifest SHA256", self.discovery_manifest_sha256),
            ("Selected manifest SHA256", self.selected_manifest_sha256),
            ("Discovered selections", str(self.discovered_selections)),
            ("Selected selections", str(self.selected_selections)),
            ("Selected groups", str(self.selected_groups)),
            ("Selected test processes", str(self.selected_processes)),
            ("First-pass successful groups", str(self.first_pass_successful_groups)),
            ("First-pass failed groups", str(self.first_pass_failed_groups)),
            ("Full-group retries", str(self.full_group_retries)),
            ("Recovered groups", str(self.recovered_groups)),
            ("Timed out groups", str(self.timed_out_groups)),
            ("Isolated selection retries", str(self.isolated_selection_retries)),
            ("Test build seconds", f"{self.build_seconds:.1f}"),
            ("Build artifact seconds", f"{self.artifact_seconds:.1f}"),
            ("Discovery seconds", f"{self.discovery_seconds:.1f}"),
            ("Execution seconds", f"{self.execution_seconds:.1f}"),
            ("Total seconds", f"{self.total_seconds:.1f}"),
        ]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--group-size", type=int, default=12)
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument(
        "--groups-per-process", type=int, default=1,
        help="run this many consecutive selected groups in one process; the shard partition is unchanged",
    )
    parser.add_argument("--limit-groups", type=int)
    parser.add_argument("--shard-index", type=int)
    parser.add_argument("--shard-count", type=int)
    parser.add_argument(
        "--no-retry-non-timeout-failures",
        action="store_false",
        dest="retry_non_timeout_failures",
        help="fail immediately when a group exits without timing out",
    )
    parser.add_argument("--list-only", action="store_true")
    parser.add_argument("--parallel", action="store_true", help="run one measured Linux-style aggregate after build/discovery")
    parser.add_argument("--swift-command", default="swift")
    parser.add_argument("--swift-command-arg", action="append", default=[])
    handoff = parser.add_mutually_exclusive_group()
    handoff.add_argument("--export-build", type=Path, help="build/discover once and export a same-run hosted artifact")
    handoff.add_argument("--use-build", type=Path, help="verify/restore an exact hosted artifact; never compile")
    parser.add_argument(
        "--command", nargs=argparse.REMAINDER,
        help="run a command once inside the fixture lifecycle, preserving selection without discovery or sharding",
    )
    return parser.parse_args()


@dataclass(frozen=True)
class TestProcess:
    pid: int
    parent: int
    session: int
    birth: tuple[int, int]
    zombie: bool = False


if sys.platform == "darwin":
    class ProcBSDInfo(ctypes.Structure):
        # proc_bsdinfo from sys/proc_info.h; ps lstart loses subsecond PID identity.
        _fields_ = [
            (name, ctypes.c_uint32) for name in (
                "flags", "state", "exit_status", "pid", "parent", "uid", "gid",
                "ruid", "rgid", "svuid", "svgid", "reserved",
            )
        ] + [("comm", ctypes.c_char * 16), ("name", ctypes.c_char * 32)] + [
            (name, ctypes.c_uint32) for name in ("files", "group", "jobc", "tdev", "tpgid", "nice")
        ] + [("seconds", ctypes.c_uint64), ("microseconds", ctypes.c_uint64)]

    class ProcUniqueIdentifierInfo(ctypes.Structure):
        # sys/proc_info_private.h: 56-byte API layout, including unused reserved fields.
        _fields_ = [
            ("uuid", ctypes.c_uint8 * 16), ("uniqueid", ctypes.c_uint64),
            ("parent_uniqueid", ctypes.c_uint64), ("pidversion", ctypes.c_int32),
            ("reserved", ctypes.c_uint32), ("reserved2", ctypes.c_uint64), ("reserved3", ctypes.c_uint64),
        ]

    class ProcBSDInfoWithUniqueID(ctypes.Structure):
        _fields_ = [("bsd", ProcBSDInfo), ("unique", ProcUniqueIdentifierInfo)]

    class AuditToken(ctypes.Structure):
        _fields_ = [("val", ctypes.c_uint32 * 8)]

    _libproc = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
    _libproc.proc_pidinfo.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_int]
    _libproc.proc_pidinfo.restype = ctypes.c_int
    _libproc.proc_listpids.argtypes = [ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p, ctypes.c_int]
    _libproc.proc_listpids.restype = ctypes.c_int
    _proc_signal_with_audittoken = getattr(_libproc, "proc_signal_with_audittoken", None)
    if _proc_signal_with_audittoken is not None:
        _proc_signal_with_audittoken.argtypes = [ctypes.POINTER(AuditToken), ctypes.c_int]
        _proc_signal_with_audittoken.restype = ctypes.c_int


def darwin_pidinfo(pid: int, flavor: int, info):
    ctypes.set_errno(0)
    size = _libproc.proc_pidinfo(pid, flavor, 0, ctypes.byref(info), ctypes.sizeof(info))
    if size != ctypes.sizeof(info):
        error = ctypes.get_errno() if size <= 0 else errno.EIO
        raise OSError(error or errno.EIO, f"Cannot read process metadata for PID {pid}")
    return info


def darwin_signal_process(info: TestProcess, sig: signal.Signals) -> None:
    if _proc_signal_with_audittoken is None:
        raise OSError(errno.ENOSYS, "Darwin process cleanup requires proc_signal_with_audittoken")
    try:
        # PROC_PIDT_BSDINFOWITHUNIQID reads birth and generation from one held proc.
        current = darwin_pidinfo(info.pid, 18, ProcBSDInfoWithUniqueID())
    except (FileNotFoundError, ProcessLookupError):
        return
    if current.bsd.pid != info.pid or (current.bsd.seconds, current.bsd.microseconds) != info.birth:
        return
    # Only target PID/pidversion are used; these are not caller credentials. XNU
    # checks the real caller's permissions and binds the signal to this generation.
    token = AuditToken()
    token.val[5], token.val[7] = info.pid, current.unique.pidversion
    error = _proc_signal_with_audittoken(ctypes.byref(token), sig)
    # libproc returns errno directly, not -1/errno. An exec can stale this token;
    # a later cleanup attempt obtains a fresh generation only after matching birth.
    if error and error != errno.ESRCH:
        raise OSError(error, f"Cannot signal process identity for PID {info.pid}")


def test_process(pid: int) -> TestProcess | None:
    try:
        if sys.platform == "darwin":
            info = darwin_pidinfo(pid, 3, ProcBSDInfo())
            zombie = info.state == 5
            try:
                session = 0 if zombie else os.getsid(pid)
            except ProcessLookupError:
                # getsid excludes exited processes; retain the birth read before that race.
                session = 0
            return TestProcess(pid, info.parent, session, (info.seconds, info.microseconds), zombie)
        if sys.platform.startswith("linux"):
            fields = Path(f"/proc/{pid}/stat").read_bytes().rsplit(b")", 1)[1].split()
            # A zombie leader can still have live threads after pthread_exit(). Linux release_task
            # removes the last nonleader before notifying the parent that the group has exited.
            zombie = fields[0] == b"Z" and int(fields[17]) == 1
            return TestProcess(pid, int(fields[1]), int(fields[3]), (int(fields[19]), 0), zombie)
        raise RuntimeError("Swift test process containment requires macOS or Linux")
    except (FileNotFoundError, ProcessLookupError):
        return None
    except (IndexError, ValueError) as error:
        raise OSError(errno.EIO, f"Incomplete process metadata for PID {pid}") from error


def test_process_ids() -> set[int]:
    # Native enumeration avoids launching ps during every ownership/cleanup poll.
    if sys.platform == "darwin":
        ctypes.set_errno(0)
        size = _libproc.proc_listpids(1, 0, None, 0)  # PROC_ALL_PIDS; result is bytes, not a PID count.
        if size <= 0 or size % ctypes.sizeof(ctypes.c_int):
            raise OSError(ctypes.get_errno() or errno.EIO, "Cannot size process inventory")
        capacity = size // ctypes.sizeof(ctypes.c_int) + 128
        for _ in range(4):
            if capacity > (2**31 - 1) // ctypes.sizeof(ctypes.c_int):
                raise OSError(errno.EOVERFLOW, "Process inventory exceeds native buffer size")
            pids = (ctypes.c_int * capacity)()
            ctypes.set_errno(0)
            size = _libproc.proc_listpids(1, 0, pids, ctypes.sizeof(pids))
            if size <= 0 or size % ctypes.sizeof(ctypes.c_int) or size > ctypes.sizeof(pids):
                raise OSError(ctypes.get_errno() or errno.EIO, "Cannot enumerate process inventory")
            if size < ctypes.sizeof(pids):
                return {pid for pid in pids[: size // ctypes.sizeof(ctypes.c_int)] if pid > 0}
            # A full buffer may omit descendants; retry growth instead of accepting a partial inventory.
            capacity *= 2
        raise OSError(errno.EAGAIN, "Process inventory kept growing during enumeration")
    if sys.platform.startswith("linux"):
        return {
            int(path.name) for path in Path("/proc").iterdir()
            if path.name.isascii() and path.name.isdecimal() and int(path.name) > 0
        }
    raise RuntimeError("Swift test process containment requires macOS or Linux")


def test_process_snapshot(required: Iterable[int] = ()) -> dict[int, TestProcess]:
    # Numeric metadata only; never inspect command lines or environments of peer jobs.
    pids = test_process_ids()
    required = set(required)
    snapshot = {}
    for pid in pids | required:
        try:
            info = test_process(pid)
        except OSError:
            if pid in required:
                raise
            continue
        if info is not None:
            snapshot[pid] = info
    return snapshot


class TestProcessOwnership:
    def __init__(self, root: TestProcess, process: subprocess.Popen | None = None):
        self.root = root
        self.process = process
        self.known = {root.pid: root.birth}
        self.sessions = {root.pid: root.birth} if root.session == root.pid else {}
        self.pending_members: dict[int, TestProcess] = {}
        self.pending_sessions: dict[int, set[int]] = {}

    def refresh(self, *, observing: bool = False) -> dict[int, TestProcess]:
        snapshot = test_process_snapshot(self.known.keys() | self.sessions.keys() | self.pending_members.keys())
        if self.process is not None:
            if self.process.returncode is not None:
                raise RuntimeError("Test root was reaped before cleanup completed")
            exited = unreaped_exit_code(self.process) is not None
            current_root = snapshot.get(self.root.pid)
            if current_root is not None and self.root.birth == (0, 0):
                self.root = TestProcess(
                    current_root.pid, current_root.parent, self.process.pid, current_root.birth, current_root.zombie)
                self.known[self.root.pid] = current_root.birth
                self.sessions[self.root.pid] = current_root.birth
            elif current_root is not None and current_root.birth != self.root.birth:
                raise RuntimeError("Test root identity changed before cleanup completed")
            # Darwin can hide metadata before exit becomes waitable. The unreaped child
            # still anchors its PID/session; only wait status establishes root completion.
            snapshot[self.root.pid] = TestProcess(
                self.root.pid, self.root.parent, self.root.session, self.root.birth, exited)
        owned = {pid: info for pid, info in snapshot.items() if self.known.get(pid) == info.birth}
        checked_sessions = {}
        replaced_sessions = set()
        while True:
            self.known.update({pid: info.birth for pid, info in owned.items()})
            self.sessions.update({pid: info.birth for pid, info in owned.items() if info.session == pid})
            for sid, birth in self.sessions.items():
                if sid in checked_sessions:
                    continue
                if self.process is not None and sid == self.root.pid:
                    checked_sessions[sid] = True
                    continue
                anchor = snapshot.get(sid)
                # Recheck AFTER enumeration: the leader might have been reaped during the snapshot.
                current = test_process(sid) if anchor is not None and anchor.birth == birth else None
                checked_sessions[sid] = current is not None and current.birth == birth
                if (anchor is not None and anchor.birth != birth) or (current is not None and current.birth != birth):
                    replaced_sessions.add(sid)
            additions = {
                pid: info for pid, info in snapshot.items()
                if pid not in owned and (
                    (info.parent in owned and info.birth >= owned[info.parent].birth)
                    or (checked_sessions.get(info.session, False) and info.birth >= self.sessions[info.session])
                )
            }
            if not additions:
                break
            owned.update(additions)
        # Uncertain members can change sessions. Retain their births until confirmed gone
        # or independently attributed; keeping only the old SID could silently lose them.
        pending_members = {
            pid: info for pid, info in self.pending_members.items()
            if pid in snapshot and snapshot[pid].birth == info.birth
        }
        for sid in list(self.sessions):
            if checked_sessions[sid]:
                continue
            members = {pid for pid, info in snapshot.items() if info.session == sid and not info.zombie}
            if members - owned.keys():
                # A nested owner may still be draining its hidden, unreaped child's session.
                # Observation retains uncertainty; cleanup never adopts or signals these PIDs.
                if observing and self.process is not None and not exited and sid not in replaced_sessions:
                    pending_members.update({pid: snapshot[pid] for pid in members - owned.keys()})
                else:
                    raise RuntimeError(
                        f"Lost test session continuity for SID {sid}; "
                        f"cannot attribute PIDs {sorted(members - owned.keys())}")
            if not members:
                del self.sessions[sid]
        pending_members = {pid: info for pid, info in pending_members.items() if pid not in owned}
        # Uncertainty follows observed ancestry and live pending session leaders, without
        # granting ownership. Use current sessions after migration; old SIDs are not anchors.
        while True:
            additions = {
                pid: info for pid, info in snapshot.items()
                if pid not in owned and pid not in pending_members and (
                    (info.parent in pending_members and info.birth >= pending_members[info.parent].birth)
                    or (info.session in pending_members and snapshot[info.session].session == info.session
                        and not snapshot[info.session].zombie and info.birth >= pending_members[info.session].birth)
                )
            }
            if not additions:
                break
            pending_members.update(additions)
        # Matching zombies can still prove ancestry above, but do not themselves need draining.
        pending_members = {pid: info for pid, info in pending_members.items() if not snapshot[pid].zombie}
        pending_sessions: dict[int, set[int]] = {}
        for pid, info in pending_members.items():
            pending_sessions.setdefault(info.session, set()).add(pid)
        if pending_sessions and (not observing or self.process is None or exited):
            raise RuntimeError(f"Lost test session continuity; cannot attribute pending PIDs {sorted(pending_members)}")
        # Confirmed exits/replacements retire; unavailable known metadata raises before reaching here.
        self.known = {pid: info.birth for pid, info in owned.items()}
        self.pending_members = pending_members
        self.pending_sessions = pending_sessions
        return {pid: info for pid, info in owned.items() if not info.zombie}

    def send(self, info: TestProcess, sig: signal.Signals) -> None:
        descriptor = None
        try:
            if self.process is not None and info.pid == self.process.pid:
                if self.process.returncode is not None:
                    raise RuntimeError("Test root was reaped before cleanup completed")
                # Direct-child signal authority comes from wait ownership, not metadata
                # which may already be hidden (or a placeholder for an unobserved birth).
                if unreaped_exit_code(self.process) is None:
                    os.kill(self.process.pid, sig)
                return
            if sys.platform.startswith("linux") and hasattr(os, "pidfd_open"):
                descriptor = os.pidfd_open(info.pid)
            current = test_process(info.pid)
            if current is None or current.birth != self.known.get(info.pid) or current.birth != info.birth:
                return
            if descriptor is not None:
                signal.pidfd_send_signal(descriptor, sig)
            elif sys.platform == "darwin":
                darwin_signal_process(info, sig)
            else:
                os.kill(info.pid, sig)
        except ProcessLookupError:
            pass
        finally:
            if descriptor is not None:
                os.close(descriptor)

    def drain(self, process: subprocess.Popen) -> None:
        try:
            self._drain(process)
        except BaseException:
            # If enumeration fails, still stop identities already proven ours, then fail closed.
            for pid, birth in self.known.items():
                try:
                    info = test_process(pid)
                    if info is not None and info.birth == birth:
                        self.send(info, signal.SIGKILL)
                except OSError as error:
                    print(f"Cannot verify cleanup PID {pid}: errno={error.errno}", file=sys.stderr, flush=True)
            try:
                stop_unreaped_child(process)
            except (OSError, subprocess.TimeoutExpired) as error:
                print(f"Direct child cleanup failed: {type(error).__name__}", file=sys.stderr, flush=True)
            raise

    def _drain(self, process: subprocess.Popen) -> None:
        started = time.monotonic()
        terminated: set[tuple[int, tuple[int, int]]] = set()
        while True:
            owned = self.refresh()
            if not owned:
                process.wait(timeout=1)
                return
            elapsed = time.monotonic() - started
            if elapsed >= 5:
                # Never begin a retry while a known child is still running.
                raise RuntimeError(f"Could not drain owned test processes within 5s: {sorted(owned)}")
            for info in owned.values():
                identity = (info.pid, info.birth)
                if elapsed >= 3:
                    self.send(info, signal.SIGKILL)
                elif identity not in terminated:
                    self.send(info, signal.SIGTERM)
                    terminated.add(identity)
            time.sleep(0.1)


class RunningTests:
    """The Swift Testing tests that a live command has started and not finished.

    `swift test` buffers its console output, so a stuck command has shown nothing about the stuck
    test and loses that text when it is stopped. Its event stream is written as each test starts.
    """

    def __init__(self, command: list[str]):
        self.path = Path(command[command.index(EVENT_STREAM_OPTION) + 1]) if EVENT_STREAM_OPTION in command else None
        self.offset = 0
        self.tests: dict[str, None] = {}

    def describe(self) -> str:
        try:
            with self.path.open("rb") as stream:
                stream.seek(self.offset)
                lines = stream.readlines()
        except OSError:
            lines = []
        for line in lines:
            if not line.endswith(b"\n"):
                break
            self.offset += len(line)
            try:
                payload = json.loads(line)["payload"]
                kind, test = payload.get("kind"), payload.get("testID")
                # Suites start and end too; only a test's identifier ends in its source position.
                if kind == "testStarted" and re.search(r"\.swift:\d+:\d+$", test):
                    self.tests[test] = None
                elif kind == "testEnded":
                    self.tests.pop(test, None)
            except (ValueError, KeyError, TypeError, AttributeError):
                continue
        return ", ".join(self.tests) or "no Swift Testing test (starting, finishing or in an XCTest class)"


def unreaped_exit_code(process: subprocess.Popen) -> int | None:
    result = os.waitid(os.P_PID, process.pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
    if result is None:
        return None
    return result.si_status if result.si_code == os.CLD_EXITED else -result.si_status


def stop_unreaped_child(process: subprocess.Popen) -> None:
    # The direct child is ours even if native metadata initialization failed. Do not use
    # Popen.terminate/poll: they may reap it and permit its PID/session to be recycled.
    if process.returncode is not None:
        return
    if unreaped_exit_code(process) is not None:
        process.wait(timeout=2)
        return
    try:
        os.kill(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    deadline = time.monotonic() + 3
    while unreaped_exit_code(process) is None and time.monotonic() < deadline:
        time.sleep(0.1)
    if unreaped_exit_code(process) is None:
        try:
            os.kill(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    process.wait(timeout=2)


def run_command(command: list[str], timeout: int | None = None, *, stdout=None, stderr=None) -> int:
    if command and Path(command[0]).name == "swift":
        try:
            with build_jobs.admission(command, cleanup_proved=lambda: _scratch_cleanup_safe) as bounded:
                producer = workspace_attest.begin_command(command, 'swift-test-command')
                result = None
                try:
                    result = _run_command(bounded, timeout, stdout=stdout, stderr=stderr)
                    return result
                finally:
                    workspace_attest.finalize(producer, result, _scratch_cleanup_safe, sys.exc_info()[1])
        except build_jobs.AdmissionError as error:
            print(f"build not started: {error}", file=sys.stderr, flush=True)
            return 75
    return _run_command(command, timeout, stdout=stdout, stderr=stderr)


def _run_command(command: list[str], timeout: int | None = None, *, stdout=None, stderr=None) -> int:
    global _scratch_cleanup_safe
    if sys.platform != "darwin" and not sys.platform.startswith("linux"):
        raise RuntimeError("Swift test process containment requires macOS or Linux")
    if not all(hasattr(os, name) for name in ("waitid", "P_PID", "WEXITED", "WNOHANG", "WNOWAIT")):
        raise RuntimeError("Swift test process containment requires waitid with WNOWAIT")
    print(f"+ {' '.join(command)}", file=sys.stderr, flush=True)
    started = time.monotonic()
    ownership = None
    process = None
    result_code = None
    launch_id = None
    launching = True
    deferred_signals = []

    def cancellation(signum, frame):
        if launching:
            deferred_signals.append(signum)
        else:
            cancellation_exit(signum, frame)

    previous_handlers = {sig: signal.signal(sig, cancellation) for sig in CANCELLATION_SIGNALS}
    try:
        process = subprocess.Popen(command, start_new_session=True, stdout=stdout, stderr=stderr)
        launching = False
        if deferred_signals:
            cancellation_exit(deferred_signals[0], None)
        root = test_process(process.pid)
        if root is None:
            exited = unreaped_exit_code(process) is not None
            # Missing metadata can precede a waitable exit. Zero is only a placeholder
            # for this unreaped handle; ordinary polling retains the existing deadline.
            root = TestProcess(process.pid, os.getpid(), process.pid, (0, 0), exited)
        # Popen established this session even if getsid now races with the command's exit.
        root = TestProcess(root.pid, root.parent, process.pid, root.birth, root.zombie)
        ownership = TestProcessOwnership(root, process)
        if _campaign is not None:
            launch_id = _campaign.next_process()
            emit_evidence("process-start", launch_id=launch_id, attempt_id=_campaign.attempt_id,
                          pid=root.pid, birth=list(root.birth), session=root.session, command=command,
                          environment=_campaign.process_environment())
        next_diagnostic = started + DIAGNOSTIC_SECONDS
        running_tests = RunningTests(command)
        poll = 0.01
        while True:
            if _campaign is not None:
                _campaign.check_budget()
            owned = ownership.refresh(observing=True)
            result = unreaped_exit_code(process)
            if result is not None:
                result_code = result
                return result
            now = time.monotonic()
            if timeout is not None and now - started >= timeout:
                print(f"::warning::Command timed out after {timeout}s: {' '.join(command)}", file=sys.stderr, flush=True)
                if running_tests.path is not None:
                    print(f"Still running: {running_tests.describe()}", file=sys.stderr, flush=True)
                result_code = 124
                return 124
            if now >= next_diagnostic:
                # The step or job limit can end this process before the watchdog does: name the test now.
                running = f" running={running_tests.describe()}" if running_tests.path is not None else ""
                print(f"Swift test command pid={process.pid} elapsed={now - started:.1f}s owned={sorted(owned)}{running}",
                      file=sys.stderr, flush=True)
                next_diagnostic = now + DIAGNOSTIC_SECONDS
            # Back off from a short first poll: most commands exit well under the 0.5 s ceiling,
            # and a fixed 0.5 s quantum made every short probe cost at least that long.
            wait = min(poll, 0.5) if timeout is None else min(poll, 0.5, max(0, timeout - (now - started)))
            poll = min(poll * 2, 0.5)
            time.sleep(wait)
    finally:
        # SwiftPM children can create their own groups; killing only the root group leaks them.
        propagating_error = sys.exc_info()[0] is not None
        for sig in CANCELLATION_SIGNALS:
            signal.signal(sig, signal.SIG_IGN)
        try:
            if process is None:
                pass
            elif ownership is None:
                # Direct-child cleanup cannot establish unobserved descendant ownership.
                _scratch_cleanup_safe = False
                stop_unreaped_child(process)
            else:
                ownership.drain(process)
                if _campaign is not None and launch_id is not None:
                    emit_evidence("process-drained", launch_id=launch_id, pid=root.pid, birth=list(root.birth))
        except BaseException as error:
            _scratch_cleanup_safe = False
            if _campaign is not None:
                try:
                    emit_evidence("process-drain-failed", launch_id=launch_id, error=type(error).__name__)
                except Exception as evidence_error:
                    print(f"Drain evidence also failed: {evidence_error}", file=sys.stderr, flush=True)
            if not propagating_error:
                raise CommandDrainError(str(error), result_code or 1) from error
            print(f"Cleanup also failed: {type(error).__name__}: {error}", file=sys.stderr, flush=True)
        finally:
            for sig, handler in previous_handlers.items():
                signal.signal(sig, handler)


def run_probe_command(command: list[str], timeout: int | None = None) -> subprocess.CompletedProcess[str]:
    """Thread-safe capture for short read-only host/toolchain probes without OS-wide PID polling."""
    process = subprocess.Popen(
        command, start_new_session=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    try:
        stdout, stderr = process.communicate(timeout=timeout)
        return subprocess.CompletedProcess(command, process.returncode, stdout, stderr)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            process.communicate(timeout=2)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.communicate()
        raise


run_probe_command._thread_safe = True


def run_captured_command(command: list[str], timeout: int | None = None) -> subprocess.CompletedProcess[str]:
    parent = fixture_scratch_parent(dict(os.environ))
    # Regular files cannot deadlock on a full pipe or a descendant-held output descriptor.
    outputs = []
    result = None
    try:
        for _ in range(2):
            outputs.append(tempfile.NamedTemporaryFile(mode="w+t", prefix=".command-output-", dir=parent, delete=False))
        stdout, stderr = outputs
        result = run_command(command, timeout=timeout, stdout=stdout, stderr=stderr)
        stdout.seek(0)
        stderr.seek(0)
        return subprocess.CompletedProcess(command, result, stdout.read(), stderr.read())
    finally:
        propagating_error = sys.exc_info()[0] is not None
        cleanup_error = None
        for output in outputs:
            try:
                output.close()
                if _scratch_cleanup_safe:
                    Path(output.name).unlink()
                else:
                    print(f"Preserving command output after unproved drain: {output.name}", file=sys.stderr, flush=True)
            except OSError as error:
                cleanup_error = error
                print(f"Command output cleanup failed for {output.name}: {error}", file=sys.stderr, flush=True)
        if cleanup_error is not None and not propagating_error:
            raise CommandDrainError(str(cleanup_error), result or 1) from cleanup_error


def is_missing_sparkle_runtime_failure(result: subprocess.CompletedProcess[str]) -> bool:
    output = f"{result.stdout}\n{result.stderr}"
    return (
        "Library not loaded: @rpath/Sparkle.framework/Versions/B/Sparkle" in output
        and "PackageFrameworks/Sparkle.framework" in output
    )


def valid_sparkle_runtime(path: Path) -> bool:
    return path.is_dir() and any(
        (path / "Versions" / version / "Sparkle").is_file()
        for version in ("Current", "B")
    )


def sparkle_runtime_matches_source(destination: Path, source: Path) -> bool:
    if not destination.is_symlink():
        return False
    try:
        return destination.resolve(strict=True) == source.resolve(strict=True)
    except (OSError, RuntimeError):
        return False


def repair_sparkle_test_runtime(swift_command: list[str]) -> bool:
    result = run_captured_command([*swift_command, "build", "--show-bin-path"])
    if result.returncode != 0:
        return False
    lines = [line.strip() for line in result.stdout.splitlines() if line.strip()]
    if len(lines) != 1:
        return False

    bin_dir = Path(lines[0])
    if not bin_dir.is_absolute():
        bin_dir = Path.cwd() / bin_dir
    source = bin_dir / "Sparkle.framework"
    if not valid_sparkle_runtime(source):
        return False

    package_frameworks = bin_dir / "PackageFrameworks"
    package_frameworks.mkdir(parents=True, exist_ok=True)
    destination = package_frameworks / "Sparkle.framework"
    lock_path = package_frameworks / ".sparkle-runtime.lock"
    with lock_path.open("a+") as lock_file:
        fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
        if sparkle_runtime_matches_source(destination, source):
            return True
        if destination.exists() and not destination.is_symlink():
            return valid_sparkle_runtime(destination)

        temporary = package_frameworks / f".Sparkle.framework.{os.getpid()}.{time.time_ns()}"
        try:
            temporary.symlink_to(Path("..") / "Sparkle.framework", target_is_directory=True)
            os.replace(temporary, destination)
        except IsADirectoryError:
            return valid_sparkle_runtime(destination)
        finally:
            if temporary.is_symlink():
                temporary.unlink()
        return sparkle_runtime_matches_source(destination, source)


def manifest_digest(names: Iterable[str]) -> str:
    return hashlib.sha256(("\n".join(sorted(names)) + "\n").encode("utf-8")).hexdigest()


def emit_evidence(event: str, **fields) -> None:
    record = {
        "schema": "codexbar.swift-test-evidence/v1",
        "event": event,
        "source_revision": os.environ.get("GITHUB_SHA"),
        **fields,
    }
    print(f"Swift test evidence: {json.dumps(record, sort_keys=True)}", file=sys.stderr, flush=True)
    if _campaign is not None:
        _campaign.record(record)


def check_native_evidence_support(swift_command: list[str]) -> None:
    result = run_captured_command([*swift_command, "test", "--skip-build", "--help-hidden"])
    help_text = result.stdout + "\n" + result.stderr
    (_campaign.root / "native-help.txt").write_text(help_text)
    supported = result.returncode == 0 and all(
        flag in help_text for flag in ("--event-stream-version", "--event-stream-output-path")
    )
    emit_evidence("native-support", advertised_options=supported, event_stream_version=0,
                  exit_code=result.returncode, parameter_identity="native fields required; v0 does not require case IDs")
    campaign.require(supported, "native toolchain does not advertise the required event stream options")
    _campaign.native_support = True


def swift_test_list(
    swift_command: list[str], stats: RunStats | None = None, *, skip_build: bool = False,
    enable_index_store: bool = False,
) -> list[TestSelection]:
    if not skip_build:
        build_started = time.monotonic()
        index_flag = "--enable-index-store" if enable_index_store else "--disable-index-store"
        build = run_captured_command([*swift_command, "build", "--build-tests", index_flag])
        if stats is not None:
            stats.build_seconds = time.monotonic() - build_started
        for output in (build.stdout, build.stderr):
            if output:
                print(output, end="" if output.endswith("\n") else "\n", file=sys.stderr, flush=True)
        build.check_returncode()
    discovery_started = time.monotonic()
    command = [*swift_command, "test", "list", "--skip-build"]
    result = run_captured_command(command)
    if not skip_build and result.returncode != 0 and is_missing_sparkle_runtime_failure(result):
        if repair_sparkle_test_runtime(swift_command):
            print("Recovered SwiftPM Sparkle test runtime; retrying discovery once.", file=sys.stderr, flush=True)
            # The missing-library diagnostic proves discovery reached the built executable.
            # Repeat discovery without another build or compiler CPU-sampling window.
            result = run_captured_command(command)
    if stats is not None:
        stats.discovery_seconds = time.monotonic() - discovery_started
    if result.returncode != 0:
        print(f"+ {swift_command[0]} test list", file=sys.stderr, flush=True)
        if result.stdout:
            print(result.stdout, end="" if result.stdout.endswith("\n") else "\n", file=sys.stderr, flush=True)
        if result.stderr:
            print(result.stderr, end="" if result.stderr.endswith("\n") else "\n", file=sys.stderr, flush=True)
        result.check_returncode()
    if stats is not None:
        stats.discovery_seconds = time.monotonic() - discovery_started
    selections: set[TestSelection] = set()
    unknown: list[str] = []
    for line in result.stdout.splitlines():
        top_level = re.fullmatch(r"(?P<module>[^.]+)\.(?:`(?P<display>.+)`|(?P<function>[^()/]+))\(\)", line)
        if top_level is not None:
            module = top_level.group("module")
            test_name = top_level.group("display") or top_level.group("function")
            selections.add(
                TestSelection(
                    name=line,
                    # SwiftPM matches top-level Swift Testing functions by their display name,
                    # not the backtick-wrapped identifier printed by `swift test list`.
                    filter_pattern=rf"{re.escape(module)}\..*{re.escape(test_name)}",
                )
            )
            continue

        if "/" in line:
            suite = line.split("/", 1)[0]
            if "." in suite:
                selections.add(
                    TestSelection(
                        name=suite,
                        filter_pattern=rf"^{re.escape(suite)}/",
                        suite_name=suite,
                    )
                )
                continue

        unknown.append(line)

    if unknown:
        rendered = "\n".join(f"- {line}" for line in unknown)
        raise RuntimeError(f"Unrecognized `swift test list` output:\n{rendered}")
    test_ids = sorted(result.stdout.splitlines())
    digest = manifest_digest(test_ids)
    if stats is not None:
        stats.test_ids = test_ids
        stats.discovered_tests = len(test_ids)
        stats.discovery_manifest_sha256 = digest
    emit_evidence("discovery", test_ids=test_ids, sha256=digest)
    return sorted(selections, key=lambda selection: selection.name)


def append_github_summary(stats: RunStats) -> None:
    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not summary_path:
        return

    with open(summary_path, "a", encoding="utf-8") as summary:
        summary.write("### macOS Swift test timing\n\n")
        summary.write("| Field | Value |\n")
        summary.write("| --- | --- |\n")
        for field, value in stats.summary_rows():
            safe_value = value.replace("|", "\\|")
            summary.write(f"| {field} | `{safe_value}` |\n")
        summary.write("\n")


def print_timing_summary(stats: RunStats) -> None:
    print("Swift test timing summary:", flush=True)
    for field, value in stats.summary_rows():
        print(f"- {field}: {value}", flush=True)


def chunks(items: list[TestSelection], size: int) -> Iterable[list[TestSelection]]:
    for index in range(0, len(items), size):
        yield items[index : index + size]


def shard_groups(
    groups: list[list[TestSelection]], shard_index: int | None, shard_count: int | None, weights=None,
) -> list[list[TestSelection]]:
    if shard_index is None and shard_count is None:
        return groups
    if shard_index is None or shard_count is None:
        raise ValueError("--shard-index and --shard-count must be passed together")
    if shard_count < 1:
        raise ValueError("--shard-count must be positive")
    if shard_index < 0 or shard_index >= shard_count:
        raise ValueError("--shard-index must be in the range [0, --shard-count)")
    # Recorded group costs pack the shards; without recordings the groups stay round-robin.
    assignment = campaign.shard_assignment(
        [[suite.name for suite in group] for group in groups], shard_count, weights)
    return [group for index, group in enumerate(groups) if assignment[index] == shard_index]


def prioritized_suites(suites: list[TestSelection]) -> list[TestSelection]:
    priority = ["CodexBarTests.CLIEntryTests"]
    ordered = [suite for name in priority for suite in suites if suite.suite_name == name]
    ordered.extend(suite for suite in suites if suite.suite_name not in priority)
    return ordered


def filtered_suites_for_environment(suites: list[TestSelection]) -> list[TestSelection]:
    if os.environ.get("GITHUB_ACTIONS") != "true" or sys.platform != "darwin":
        return suites

    # SwiftPM hangs before suite output for this executable-target suite on the Intel macOS runner.
    # Linux CI still runs it in the full Swift test lane, and local macOS runs it directly.
    skipped = {"CodexBarTests.CLIEntryTests"}
    filtered = [suite for suite in suites if suite.suite_name not in skipped]
    if len(filtered) != len(suites):
        print(f"Skipping macOS CI-only suites: {', '.join(sorted(skipped))}", file=sys.stderr, flush=True)
    return filtered


def filter_for(suites: list[TestSelection]) -> str:
    return rf"({'|'.join(suite.filter_pattern for suite in suites)})"


def run_test_command(command: list[str], timeout: int | None = None) -> int:
    events = None
    if "--no-parallel" in command:
        # Serial tests run one at a time, so the event stream names the one that is stuck.
        events = fixture_scratch_parent(dict(os.environ)) / f".test-events-{time.monotonic_ns()}.jsonl"
        command = [*command, "--event-stream-version", "0", EVENT_STREAM_OPTION, str(events)]
    try:
        captured = run_captured_command(command, timeout=timeout)
    finally:
        if events is not None and _scratch_cleanup_safe:
            events.unlink(missing_ok=True)
    for output, stream in ((captured.stdout, sys.stdout), (captured.stderr, sys.stderr)):
        if output:
            print(output, end="" if output.endswith("\n") else "\n", file=stream, flush=True)
    text = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", captured.stdout + "\n" + captured.stderr)
    swift_testing = re.findall(r"Test run with (\d+) tests?(?: in \d+ suites?)? (?:passed|failed)", text)
    xctest = re.findall(r"Test Suite '(?:All|Selected) tests'[^\n]*\n\s*Executed (\d+) tests?", text)
    counts = {"swift_testing_functions": int(swift_testing[-1]) if swift_testing else None,
              "xctest_methods": int(xctest[-1]) if xctest else None,
              "exit_code": captured.returncode}
    print("Swift test execution counts: " + json.dumps(counts, sort_keys=True), flush=True)
    return captured.returncode


def run_group(
    suites: list[TestSelection], timeout: int, swift_command: list[str], *, attempt: str = "first",
) -> int:
    started = time.monotonic()
    result = None
    pattern = filter_for(suites)
    directory = None
    attempt_id = None
    try:
        command = [*swift_command, "test", "--skip-build", "--no-parallel", "--filter", pattern]
        if _campaign is None:
            result = run_test_command(command, timeout=timeout)
        else:
            directory = _campaign.begin_attempt(attempt)
            attempt_id = _campaign.attempt_id
            command.extend(["--event-stream-version", "0", EVENT_STREAM_OPTION,
                            str(directory / "swift-testing.jsonl")])
            # Regular files retain both native consoles without pipe backpressure.
            # The command owner still drains every descendant before these handles close.
            with (directory / "stdout.txt").open("x") as stdout, (directory / "stderr.txt").open("x") as stderr:
                result = run_command(command, timeout=timeout, stdout=stdout, stderr=stderr)
        return result
    finally:
        error = sys.exc_info()[0]
        elapsed = time.monotonic() - started
        fields = {"attempt_id": attempt_id} if _campaign is not None else {}
        try:
            emit_evidence(
                "attempt", attempt=attempt, selections=[suite.name for suite in suites],
                filter_pattern=pattern, exit_code=result, error=error.__name__ if error else None,
                elapsed_seconds=round(elapsed, 6), timeout_seconds=timeout, **fields,
            )
            if directory is not None:
                for name, output in (("stdout.txt", sys.stdout), ("stderr.txt", sys.stderr)):
                    if (directory / name).exists():
                        with (directory / name).open() as captured:
                            shutil.copyfileobj(captured, output)
                        output.flush()
                _campaign.end_attempt(directory)
                campaign.bounded_root(str(_campaign.root))
        except Exception as evidence_error:
            if error is None and not result:
                raise
            print(f"Campaign attempt evidence also failed: {evidence_error}", file=sys.stderr, flush=True)
        finally:
            if _campaign is not None:
                _campaign.attempt_id = None


def retry_selections_individually(
    suites: list[TestSelection],
    timeout: int,
    swift_command: list[str],
    stats: RunStats,
) -> int:
    for suite in suites:
        stats.isolated_selection_retries += 1
        print(f"::group::Swift test retry {suite.name}", flush=True)
        retry_result = run_group([suite], timeout, swift_command, attempt="selection-retry")
        print("::endgroup::", flush=True)
        if retry_result != 0:
            return retry_result
    return 0


def run_suites() -> int:
    total_started = time.monotonic()
    args = parse_args()
    print(f"Swift test profile: {test_profiles.selected_profile()}", file=sys.stderr, flush=True)
    if _campaign is not None:
        _campaign.validate_invocation(args)
    if args.command is not None:
        if not args.command:
            print("--command requires an executable", file=sys.stderr)
            return 2
        if (args.parallel or args.list_only or args.limit_groups is not None or args.shard_index is not None
                or args.shard_count is not None or args.export_build is not None or args.use_build is not None):
            print("--command cannot be combined with discovery or shard selection", file=sys.stderr)
            return 2
        # Aggregate commands retain their enclosing job's deadline and original test selection.
        # The existing command owner still drains descendants before fixture cleanup.
        return run_command(args.command)
    stats = RunStats(
        group_size=args.group_size,
        groups_per_process=args.groups_per_process,
        shard_index=args.shard_index,
        shard_count=args.shard_count,
    )
    if args.group_size < 1:
        print("--group-size must be positive", file=sys.stderr)
        return 2
    if args.groups_per_process < 1:
        print("--groups-per-process must be positive", file=sys.stderr)
        return 2

    swift_command = [args.swift_command, *args.swift_command_arg]
    result = 0
    restored_identity = None
    producer = workspace_attest.begin(Path.cwd(), 'swift-test-suites', [
        Path.cwd() / '.build', *([args.export_build] if args.export_build is not None else [])])
    try:
        if args.export_build is not None:
            if (args.parallel or args.list_only or args.limit_groups is not None or args.shard_index is not None
                    or args.shard_count is not None or _campaign is not None):
                raise ValueError("--export-build cannot select test execution, shards, limits or a campaign")
        current = None
        restored = None
        probe_capture = run_probe_command if _campaign is None else run_captured_command
        if args.export_build is not None or args.use_build is not None:
            current = build_artifact.identity(Path.cwd(), dict(os.environ), swift_command, probe_capture)
        if args.use_build is not None:
            artifact_started = time.monotonic()
            native_state = build_artifact.native_precheck(Path.cwd(), probe_capture, swift_command)
            if native_state is not None:
                emit_evidence("native-host-precheck", status="complete" if native_state["host"] else "unavailable",
                              reason=native_state["reason"], host_seconds=native_state["host_seconds"],
                              diagnostic=native_state.get("diagnostic"))
            restored = build_artifact.restore_build(
                Path.cwd(), args.use_build, os.environ.get("CODEXBAR_TEST_BUILD_MANIFEST_SHA256"), current,
                native_state=native_state,
                native_observer=lambda **fields: emit_evidence("native-compatibility", **fields),
            )
            info = (Path.cwd() / ".build").stat()
            restored_identity = (info.st_dev, info.st_ino)
            stats.artifact_seconds = time.monotonic() - artifact_started
            emit_evidence("build-restored", identity=current, archive_sha256=restored["archive_sha256"],
                          payload_bytes=restored["payload_bytes"], seconds=stats.artifact_seconds)
        if _campaign is not None:
            check_native_evidence_support(swift_command)
        if args.parallel and (args.list_only or args.limit_groups is not None or args.shard_index is not None
                              or args.shard_count is not None or _campaign is not None):
            print("--parallel cannot be combined with discovery-only, shards, limits or a macOS campaign", file=sys.stderr)
            result = 2
            return result
        if args.export_build is not None:
            preflight = build_artifact.native_precheck(Path.cwd(), probe_capture, swift_command)
            if preflight is not None:
                tool_runtime, tool_seconds = build_artifact.native_finish(
                    preflight, Path.cwd() / ".build", include_build=False)
                host_complete = preflight["host"] is not None
                build_allowed = not host_complete or tool_runtime["status"] == "complete"
                emit_evidence("native-tool-preflight", status=tool_runtime["status"],
                              host_status="complete" if host_complete else "unavailable",
                              build_allowed=build_allowed,
                              reason=tool_runtime.get("reason"), host_seconds=preflight["host_seconds"],
                              closure_seconds=tool_seconds, diagnostic=tool_runtime.get("diagnostic"),
                              work=preflight.get("closure_work"))
                if not build_allowed:
                    raise ValueError("native selected-tool runtime closure incomplete before compilation: "
                                     + tool_runtime["reason"])
                # Unavailable host/API evidence retains exact-image fallback.
                # Complete tool preflight never replaces the post-build proof.
        # Linux XCTest discovery reads index units when generating its test entrypoint.
        discovered = swift_test_list(swift_command, stats, skip_build=args.use_build is not None,
                                     enable_index_store=args.parallel)
        if restored is not None:
            build_artifact.require(stats.test_ids == restored["test_ids"],
                                   "worker discovery differs from compiled build manifest")
        if args.export_build is not None:
            # Recollect after compilation: the bounded native budget never spans
            # the build, and the final manifest binds fresh host/runtime evidence.
            native_state = build_artifact.native_precheck(Path.cwd(), probe_capture, swift_command)

            def collect_native_runtime():
                native_runtime, native_seconds = build_artifact.native_finish(native_state, Path.cwd() / ".build")
                emit_evidence("native-compatibility-produced", status=native_runtime["status"],
                              reason=native_runtime.get("reason"), host_seconds=native_state["host_seconds"],
                              closure_seconds=native_seconds, diagnostic=native_runtime.get("diagnostic"),
                              work=native_state.get("closure_work"))
                return native_runtime

            # Discovery has drained. Both readers now see the same immutable build.
            # Keep writes and cancellation cleanup on the main thread, and join before the manifest.
            with ThreadPoolExecutor(max_workers=1) as pool:
                proof = pool.submit(collect_native_runtime) if native_state is not None else None
                artifact_started = time.monotonic()
                manifest, manifest_sha256 = build_artifact.export_build(
                    Path.cwd(), args.export_build, current, stats.test_ids,
                    resolve_native_runtime=proof.result if proof is not None else None,
                )
            stats.artifact_seconds = time.monotonic() - artifact_started
            emit_evidence("build-exported", manifest_sha256=manifest_sha256,
                          archive_sha256=manifest["archive_sha256"], archive_bytes=manifest["archive_bytes"],
                          payload_bytes=manifest["payload_bytes"], entries=manifest["entries"],
                          seconds=stats.artifact_seconds, identity=current)
            if os.environ.get("GITHUB_OUTPUT"):
                with open(os.environ["GITHUB_OUTPUT"], "a") as output:
                    output.write(f"manifest-sha256={manifest_sha256}\n")
            return 0
        suites = discovered if args.parallel else prioritized_suites(filtered_suites_for_environment(discovered))
        stats.discovered_selections = len(suites)
        if args.parallel:
            stats.selected_selections = len(suites)
            stats.selected_groups = 1
            stats.selected_manifest_sha256 = manifest_digest(suite.name for suite in suites)
            execution_started = time.monotonic()
            result = run_test_command([*swift_command, "test", "--skip-build", "--parallel"])
            stats.first_pass_successful_groups = int(result == 0)
            stats.first_pass_failed_groups = int(result != 0)
            return result

        suite_groups = list(chunks(suites, args.group_size))
        try:
            suite_groups = shard_groups(suite_groups, args.shard_index, args.shard_count,
                                        campaign.load_shard_weights())
        except ValueError as error:
            print(str(error), file=sys.stderr)
            result = 2
            return result
        if args.limit_groups is not None:
            suite_groups = suite_groups[: args.limit_groups]
        stats.selected_selections = sum(len(group) for group in suite_groups)
        stats.selected_groups = len(suite_groups)
        # Consecutive groups of this shard share one process. Assignment still uses the
        # group partition above, so every selection keeps its shard; only launches merge.
        batches = [
            (suite_groups[index : index + args.groups_per_process], [
                suite for group in suite_groups[index : index + args.groups_per_process] for suite in group])
            for index in range(0, len(suite_groups), args.groups_per_process)
        ]
        stats.selected_processes = len(batches)
        stats.selected_manifest_sha256 = manifest_digest(suite.name for group in suite_groups for suite in group)
        emit_evidence(
            "selection", groups=[[suite.name for suite in group] for group in suite_groups],
            sha256=stats.selected_manifest_sha256, shard_index=args.shard_index, shard_count=args.shard_count,
            groups_per_process=args.groups_per_process,
        )

        shard_suffix = ""
        if args.shard_index is not None and args.shard_count is not None:
            shard_suffix = f" in shard {args.shard_index + 1}/{args.shard_count}"
        print(
            f"Discovered {len(suites)} test selections; running {stats.selected_selections} selections "
            f"in {len(suite_groups)} groups{shard_suffix}"
            + (f" across {len(batches)} test processes" if args.groups_per_process > 1 else ""),
            file=sys.stderr,
            flush=True,
        )
        if args.list_only:
            for group in suite_groups:
                for suite in group:
                    print(suite.name)
            return 0

        if not suite_groups:
            print("No test groups selected.", flush=True)
            return 0

        execution_started = time.monotonic()
        for group_index, (members, group) in enumerate(batches, start=1):
            # The per-group watchdog scales with the groups sharing this process.
            timeout = args.timeout * len(members)
            print(
                f"::group::Swift test group {group_index}/{len(batches)} "
                f"({len(group)} selections)",
                flush=True,
            )
            group_result = run_group(group, timeout, swift_command)
            print("::endgroup::", flush=True)
            if group_result == 0:
                stats.first_pass_successful_groups += 1
                continue

            stats.first_pass_failed_groups += 1
            group_timed_out = group_result == 124
            if group_timed_out:
                stats.timed_out_groups += 1
            if len(group) == 1:
                result = group_result
                return result

            if group_result != 124:
                if not args.retry_non_timeout_failures:
                    result = group_result
                    return result

                stats.full_group_retries += 1
                print(f"Group {group_index} failed with exit code {group_result}; retrying group once", flush=True)
                retry_result = run_group(group, timeout, swift_command, attempt="group-retry")
                if retry_result == 0:
                    stats.recovered_groups += 1
                    continue
                if retry_result != 124:
                    result = retry_result
                    return result
                group_timed_out = True
                stats.timed_out_groups += 1

            print(f"Group {group_index} timed out; retrying selections one at a time", flush=True)
            retry_result = retry_selections_individually(group, args.timeout, swift_command, stats)
            if retry_result != 0:
                result = retry_result
                return result
            if group_timed_out:
                stats.recovered_groups += 1

        return result
    finally:
        terminal_error = sys.exc_info()[1]
        try:
            if restored_identity is not None:
                try:
                    build_artifact.cleanup_restored_build(Path.cwd(), restored_identity, _scratch_cleanup_safe)
                    if producer is not None:
                        try:
                            producer.mark_disposed(Path.cwd() / '.build')
                        except Exception:
                            pass  # Optional observation cannot change the proved cleanup result.
                except Exception as error:
                    print(f"Restored build cleanup failed: {error}", file=sys.stderr, flush=True)
                    if terminal_error is None and result == 0:
                        raise
        finally:
            workspace_attest.finalize(producer, result, _scratch_cleanup_safe,
                                      sys.exc_info()[1] or terminal_error)
        stats.total_seconds = time.monotonic() - total_started
        if "execution_started" in locals():
            stats.execution_seconds = time.monotonic() - execution_started
        if not args.list_only:
            print_timing_summary(stats)
            append_github_summary(stats)


def main() -> int:
    global _scratch_cleanup_safe, _campaign
    _scratch_cleanup_safe = True
    _campaign = None
    scratch = FixtureScratchParent()
    preparing = True
    deferred_signals = []

    def cancellation(signum, frame):
        if preparing:
            deferred_signals.append(signum)
        else:
            cancellation_exit(signum, frame)

    previous_handlers = {sig: signal.signal(sig, cancellation) for sig in CANCELLATION_SIGNALS}
    result = 1
    try:
        _campaign = campaign.Capture.from_environment()
        scratch.prepare()
        preparing = False
        if deferred_signals:
            cancellation_exit(deferred_signals[0], None)
        result = run_suites()
    except (subprocess.CalledProcessError, CommandDrainError) as error:
        print(str(error), file=sys.stderr, flush=True)
        result = error.returncode
    except SystemExit as error:
        result = error.code if isinstance(error.code, int) else 1
    except Exception as error:
        print(f"{type(error).__name__}: {error}", file=sys.stderr, flush=True)
    finally:
        for sig in CANCELLATION_SIGNALS:
            signal.signal(sig, signal.SIG_IGN)
        # A retry that passes does not excuse an attempt: the next one may reach a real account.
        if refusals := scratch.new_refusals():
            print("Tests may not reach a real website or start an installed tool. Search the output above for "
                  "'Refused:' to find the test.", *dict.fromkeys(refusals), sep="\n  ", file=sys.stderr, flush=True)
            result = result or 1
        try:
            scratch.cleanup()
        except Exception as error:
            print(f"Fixture cleanup failed: {error}", file=sys.stderr, flush=True)
            result = result or 1
        finally:
            if _campaign is not None:
                try:
                    cleanup_proved = _scratch_cleanup_safe and scratch.owned and not os.path.lexists(scratch.path)
                    _campaign.finish(result, cleanup_proved)
                except Exception as error:
                    print(f"Campaign evidence finalization failed: {error}", file=sys.stderr, flush=True)
                    result = result or 1
                finally:
                    _campaign = None
            for sig, handler in previous_handlers.items():
                signal.signal(sig, handler)
    return result if result >= 0 else 128 - result


if __name__ == "__main__":
    raise SystemExit(main())
