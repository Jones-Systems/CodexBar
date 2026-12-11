#!/usr/bin/env python3
"""Check and run the hand-crafted mutation probes in Scripts/mutation-probes.

--check-apply  every probe applies cleanly to the committed HEAD tree (a temporary index; the
               working tree is never read or written).
--run          exports HEAD into a disposable directory, proves the targeted tests pass there, then
               applies one probe at a time and requires those tests to fail. The disposable
               directory is removed afterwards unless --keep-work-dir is given.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from typing import Callable

ROOT = Path(__file__).resolve().parent.parent
PROBE_DIR = ROOT / "Scripts" / "mutation-probes"
CATEGORIES = frozenset({"refresh-admission", "cancellation", "generation-guarded-publication", "provider-parsing",
                        "account-identity", "quota-window"})
HEADER_KEYS = ("Mutation-Probe", "Category", "Guard", "Mutation", "Killed-By")
MAX_CHANGED_LINES = 4
BUILD_TIMEOUT = 3600
TEST_TIMEOUT = 1200
# The copy's own test runner allocates its fixture parent; inherited bindings would name the wrong tree.
SCRUBBED_ENVIRONMENT = ("CODEXBAR_TEST_WORKSPACE_ROOT", "CODEXBAR_TEST_SCRATCH_PARENT", "GIT_DIR",
                        "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")


class ProbeError(ValueError):
    """A probe file is malformed or not surgical."""


class InfrastructureError(RuntimeError):
    """The disposable baseline could not be prepared, so no mutant result is meaningful."""


@dataclass(frozen=True)
class Probe:
    path: Path
    name: str
    category: str
    guard: str
    mutation: str
    killed_by: str
    target: str
    changed_lines: int


@dataclass(frozen=True)
class Outcome:
    probe: Probe
    status: str  # killed | survived | uncompilable | not-applied
    evidence: str = ""


def parse_probe(path: Path, text: str | None = None) -> Probe:
    text = path.read_text(encoding="utf-8") if text is None else text
    header, separator, body = text.partition("\n\n")
    if not separator:
        raise ProbeError(f"{path.name}: missing blank line after the header")
    fields: dict[str, str] = {}
    for line in header.splitlines():
        key, colon, value = line.partition(": ")
        if not colon or key not in HEADER_KEYS or key in fields or not value.strip():
            raise ProbeError(f"{path.name}: invalid header line {line!r}")
        fields[key] = value.strip()
    missing = [key for key in HEADER_KEYS if key not in fields]
    if missing:
        raise ProbeError(f"{path.name}: missing header {', '.join(missing)}")
    expected_name = re.sub(r"^[0-9]+-", "", path.stem)
    if fields["Mutation-Probe"] != expected_name:
        raise ProbeError(f"{path.name}: Mutation-Probe must be {expected_name!r}")
    if fields["Category"] not in CATEGORIES:
        raise ProbeError(f"{path.name}: unknown category {fields['Category']!r}")
    try:
        re.compile(fields["Killed-By"])
    except re.error as error:
        raise ProbeError(f"{path.name}: Killed-By is not a test filter: {error}") from error

    sources = re.findall(r"^--- a/(\S+)$", body, re.MULTILINE)
    targets = re.findall(r"^\+\+\+ b/(\S+)$", body, re.MULTILINE)
    if len(targets) != 1 or sources != targets:
        raise ProbeError(f"{path.name}: a probe must modify exactly one existing file")
    target = targets[0]
    if not target.startswith("Sources/") or not target.endswith(".swift") or ".." in target.split("/"):
        raise ProbeError(f"{path.name}: a probe may mutate only product Swift source, not {target}")
    changed = sum(1 for line in body.splitlines()
                  if line.startswith(("+", "-")) and not line.startswith(("+++ ", "--- ")))
    if not 1 <= changed <= MAX_CHANGED_LINES:
        raise ProbeError(f"{path.name}: {changed} changed lines; a probe changes 1-{MAX_CHANGED_LINES}")
    return Probe(path=path, name=fields["Mutation-Probe"], category=fields["Category"], guard=fields["Guard"],
                 mutation=fields["Mutation"], killed_by=fields["Killed-By"], target=target, changed_lines=changed)


def load_probes(directory: Path = PROBE_DIR, names: list[str] | None = None) -> list[Probe]:
    probes = [parse_probe(path) for path in sorted(directory.glob("*.patch"))]
    if not probes:
        raise ProbeError(f"no probes in {directory}")
    seen: set[str] = set()
    for probe in probes:
        if probe.name in seen:
            raise ProbeError(f"duplicate probe {probe.name}")
        seen.add(probe.name)
    if names:
        unknown = sorted(set(names) - seen)
        if unknown:
            raise ProbeError(f"unknown probe(s): {', '.join(unknown)}")
        probes = [probe for probe in probes if probe.name in names]
    return probes


def git_environment(**extra: str) -> dict[str, str]:
    environment = {key: value for key, value in os.environ.items() if key not in SCRUBBED_ENVIRONMENT}
    environment.update(extra)
    return environment


def check_apply(probes: list[Probe], repo: Path = ROOT, ref: str = "HEAD") -> list[tuple[Probe, str]]:
    """Return (probe, error) for every probe that does not apply to `ref`; empty when all apply."""
    failures = []
    with tempfile.TemporaryDirectory(prefix="codexbar-probe-index-") as scratch:
        environment = git_environment(GIT_INDEX_FILE=str(Path(scratch) / "index"))
        subprocess.run(["git", "-C", str(repo), "read-tree", ref], env=environment, check=True,
                       capture_output=True, text=True)
        for probe in probes:
            result = subprocess.run(
                ["git", "-C", str(repo), "apply", "--check", "--cached", str(probe.path.resolve())],
                env=environment, capture_output=True, text=True)
            if result.returncode != 0:
                failures.append((probe, (result.stderr or result.stdout).strip()))
    return failures


def execute_logged(argv: list[str], cwd: Path, log_path: Path, timeout: int) -> int:
    print(f"+ {' '.join(argv)}  (log: {log_path})", flush=True)
    with log_path.open("w", encoding="utf-8") as log:
        try:
            return subprocess.run(argv, cwd=cwd, stdout=log, stderr=subprocess.STDOUT, env=git_environment(),
                                  timeout=timeout).returncode
        except subprocess.TimeoutExpired:
            log.write(f"\n[run_mutation_probes] timed out after {timeout} s\n")
            return 124


def failure_evidence(log_path: Path, limit: int = 6) -> str:
    try:
        lines = log_path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    marked = [line.strip() for line in lines if re.search(r"✘|error:|failed|Fatal error", line)]
    return "\n".join((marked or lines[-limit:])[:limit])


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def apply_patch(patch: Path, source: Path, reverse: bool = False) -> subprocess.CompletedProcess:
    # The ceiling keeps Git from discovering a repository above the disposable copy.
    argv = ["git", "apply", *(["-R"] if reverse else []), str(patch.resolve())]
    return subprocess.run(argv, cwd=source, capture_output=True, text=True,
                          env=git_environment(GIT_CEILING_DIRECTORIES=str(source.parent)))


def export_head(repo: Path, source: Path) -> None:
    source.mkdir()
    archive = subprocess.Popen(["git", "-C", str(repo), "archive", "--format=tar", "HEAD"],
                               stdout=subprocess.PIPE, env=git_environment())
    try:
        extract = subprocess.run(["tar", "-x", "-f", "-", "-C", str(source)], stdin=archive.stdout)
    finally:
        archive.stdout.close()
    if archive.wait() != 0 or extract.returncode != 0:
        raise InfrastructureError("could not export HEAD into the disposable copy")


def default_work_parent() -> Path:
    """Parent for the disposable copy when --work-dir is omitted.

    macOS resolves the system temporary directory under /private. Foundation's standardizedFileURL strips that
    prefix only from paths that exist, so Claude credential profile identities derived from fixture paths shift
    when a fixture file appears, and path-sensitive baseline suites fail in the copy.
    """
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Caches" / "codexbar-mutation-probes"
    return Path(tempfile.gettempdir())


def run_probes(probes: list[Probe], repo: Path = ROOT, *, work_dir: Path | None = None, keep: bool = False,
               execute: Callable[[list[str], Path, Path, int], int] = execute_logged) -> list[Outcome]:
    if work_dir is None:
        work_dir = default_work_parent()
        work_dir.mkdir(parents=True, exist_ok=True)
    parent = work_dir.resolve()
    if parent == repo.resolve() or repo.resolve() in parent.parents:
        raise InfrastructureError(f"the work directory must be outside {repo}")
    root = Path(tempfile.mkdtemp(prefix="codexbar-mutation-probes-", dir=parent))
    print(f"Disposable copy: {root}", flush=True)
    try:
        source, logs = root / "src", root / "logs"
        logs.mkdir()
        export_head(repo, source)
        runner = str(source / "Scripts" / "test.sh")
        build = [runner, "--command", "swift", "build", "--build-tests"]

        def run_tests(pattern: str, log_path: Path) -> int:
            return execute([runner, "--command", "swift", "test", "--skip-build", "--filter", pattern],
                           source, log_path, TEST_TIMEOUT)

        if execute(build, source, logs / "baseline-build.log", BUILD_TIMEOUT) != 0:
            raise InfrastructureError(f"baseline build failed: {failure_evidence(logs / 'baseline-build.log')}")
        filters = sorted({probe.killed_by for probe in probes})
        baseline_log = logs / "baseline-tests.log"
        if run_tests("(" + "|".join(filters) + ")", baseline_log) != 0:
            raise InfrastructureError(f"baseline tests failed, so no mutant result is meaningful:\n"
                                      f"{failure_evidence(baseline_log)}")
        baseline_output = baseline_log.read_text(encoding="utf-8", errors="replace")
        unmatched = [pattern for pattern in filters if not re.search(pattern, baseline_output)]
        if unmatched:
            raise InfrastructureError(f"baseline ran no test matching {', '.join(unmatched)}")

        outcomes = []
        for probe in probes:
            target = source / probe.target
            original = sha256(target)
            applied = apply_patch(probe.path, source)
            if applied.returncode != 0:
                outcomes.append(Outcome(probe, "not-applied", applied.stderr.strip()))
                continue
            try:
                build_log, test_log = logs / f"{probe.name}-build.log", logs / f"{probe.name}-tests.log"
                if execute(build, source, build_log, BUILD_TIMEOUT) != 0:
                    outcomes.append(Outcome(probe, "uncompilable", failure_evidence(build_log)))
                elif run_tests(probe.killed_by, test_log) != 0:
                    outcomes.append(Outcome(probe, "killed", failure_evidence(test_log)))
                else:
                    outcomes.append(Outcome(probe, "survived"))
            finally:
                restored = apply_patch(probe.path, source, reverse=True)
                if restored.returncode != 0 or sha256(target) != original:
                    raise InfrastructureError(f"could not restore {probe.target} after {probe.name}")
            print(f"{probe.name}: {outcomes[-1].status}", flush=True)
        return outcomes
    finally:
        if keep:
            print(f"Kept disposable copy: {root}", flush=True)
        else:
            shutil.rmtree(root)
            print(f"Removed disposable copy: {root} (absent: {not root.exists()})", flush=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--list", action="store_true", help="describe each probe")
    mode.add_argument("--check-apply", action="store_true", help="require every probe to apply to HEAD")
    mode.add_argument("--run", action="store_true", help="require the targeted tests to kill each probe")
    parser.add_argument("--probe", action="append", dest="probes", metavar="NAME",
                        help="limit --run or --check-apply to this probe (repeatable)")
    parser.add_argument("--work-dir", type=Path,
                        help="parent for the disposable copy (default: ~/Library/Caches/codexbar-mutation-probes "
                             "on macOS, the system temp directory elsewhere)")
    parser.add_argument("--keep-work-dir", action="store_true", help="keep the disposable copy and its logs")
    args = parser.parse_args(argv)

    try:
        probes = load_probes(names=args.probes)
    except ProbeError as error:
        print(f"invalid probe: {error}", file=sys.stderr)
        return 1

    if args.list:
        for probe in probes:
            print(f"{probe.name} [{probe.category}] {probe.target}\n  guard: {probe.guard}\n"
                  f"  mutation: {probe.mutation}\n  killed by: {probe.killed_by}")
        return 0

    failures = check_apply(probes)
    for probe in probes:
        error = next((message for failed, message in failures if failed is probe), None)
        print(f"{'FAIL' if error else 'ok  '} {probe.path.name}" + (f": {error}" if error else ""))
    if failures or args.check_apply:
        print(f"{len(probes) - len(failures)}/{len(probes)} probes apply to HEAD")
        return 1 if failures else 0

    try:
        outcomes = run_probes(probes, work_dir=args.work_dir, keep=args.keep_work_dir)
    except InfrastructureError as error:
        print(f"mutation run aborted: {error}", file=sys.stderr)
        return 2
    for outcome in outcomes:
        print(f"{outcome.status:>12}  {outcome.probe.name}  ({outcome.probe.killed_by})")
        if outcome.evidence:
            print("              " + outcome.evidence.replace("\n", "\n              "))
    killed = sum(outcome.status == "killed" for outcome in outcomes)
    print(f"{killed}/{len(outcomes)} mutants killed")
    return 0 if killed == len(outcomes) else 1


if __name__ == "__main__":
    sys.exit(main())
