#!/usr/bin/env python3
"""Hermetic tests for Scripts/run_mutation_probes.py; no Swift build or test runs."""
from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))

import run_mutation_probes as probes  # noqa: E402

HEADER = """Mutation-Probe: flip-guard
Category: provider-parsing
Guard: Values above the limit are rejected.
Mutation: `>` becomes `<=`.
Killed-By: GuardTests

"""
DIFF = """--- a/Sources/Core/Guard.swift
+++ b/Sources/Core/Guard.swift
@@ -1,3 +1,3 @@
 func accepts(_ value: Int) -> Bool {
-    !(value > 10)
+    !(value <= 10)
 }
"""
SOURCE = "func accepts(_ value: Int) -> Bool {\n    !(value > 10)\n}\n"


def git(repo: Path, *args: str) -> str:
    environment = probes.git_environment(GIT_AUTHOR_NAME="Fixture", GIT_AUTHOR_EMAIL="fixture@example.com",
                                         GIT_COMMITTER_NAME="Fixture", GIT_COMMITTER_EMAIL="fixture@example.com",
                                         GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
    return subprocess.run(["git", "-C", str(repo), *args], env=environment, check=True,
                          capture_output=True, text=True).stdout


class ParseTests(unittest.TestCase):
    def parse(self, text: str, name: str = "01-flip-guard.patch") -> probes.Probe:
        return probes.parse_probe(Path(name), text)

    def test_parses_header_and_single_file_diff(self):
        probe = self.parse(HEADER + DIFF)
        self.assertEqual((probe.name, probe.category, probe.killed_by), ("flip-guard", "provider-parsing", "GuardTests"))
        self.assertEqual((probe.target, probe.changed_lines), ("Sources/Core/Guard.swift", 2))

    def test_empty_context_lines_are_not_changes(self):
        # git apply reads an empty patch line as blank context; editors may strip a lone space.
        text = HEADER + DIFF.replace("@@ -1,3 +1,3 @@\n", "@@ -1,4 +1,4 @@\n\n")
        self.assertEqual(self.parse(text).changed_lines, 2)

    def test_rejects_malformed_or_unsurgical_probes(self):
        second_file = DIFF.replace("Guard.swift", "Other.swift")
        cases = {
            "missing key": HEADER.replace("Guard: Values above the limit are rejected.\n", "") + DIFF,
            "unknown category": HEADER.replace("provider-parsing", "style") + DIFF,
            "name mismatch": HEADER.replace("flip-guard", "other-name") + DIFF,
            "bad filter": HEADER.replace("GuardTests", "(unclosed") + DIFF,
            "two files": HEADER + DIFF + second_file,
            "test target": HEADER + DIFF.replace("Sources/Core", "Tests/CoreTests"),
            "too large": HEADER + DIFF.replace("-    !(value > 10)\n", "-    !(value > 10)\n-a\n-b\n-c\n"),
            "no header break": HEADER.rstrip("\n") + "\n" + DIFF.replace("\n\n", "\n"),
        }
        for label, text in cases.items():
            with self.subTest(label), self.assertRaises(probes.ProbeError):
                self.parse(text)

    def test_repository_probes_cover_every_category(self):
        loaded = probes.load_probes()
        # A small curated set, not generated mutation testing; raise the ceiling deliberately with new probes.
        self.assertTrue(5 <= len(loaded) <= 12, [probe.name for probe in loaded])
        self.assertEqual({probe.category for probe in loaded}, probes.CATEGORIES)
        self.assertEqual(len({probe.name for probe in loaded}), len(loaded))


class RepositoryTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="codexbar-probe-test-")
        self.addCleanup(self.scratch.cleanup)
        base = Path(self.scratch.name)
        self.repo, self.probe_dir, self.work = base / "repo", base / "probes", base / "work"
        for directory in (self.repo / "Sources" / "Core", self.probe_dir, self.work):
            directory.mkdir(parents=True)
        (self.repo / "Sources" / "Core" / "Guard.swift").write_text(SOURCE)
        git(self.repo, "init", "-q")
        git(self.repo, "add", ".")
        git(self.repo, "commit", "-q", "-m", "fixture")
        (self.probe_dir / "01-flip-guard.patch").write_text(HEADER + DIFF)
        (self.probe_dir / "02-other-guard.patch").write_text(
            HEADER.replace("flip-guard", "other-guard").replace("GuardTests", "OtherTests") + DIFF)
        self.loaded = probes.load_probes(self.probe_dir)

    def test_check_apply_reads_head_not_the_working_tree(self):
        guard = self.repo / "Sources" / "Core" / "Guard.swift"
        guard.write_text("// uncommitted edit\n")
        self.assertEqual(probes.check_apply(self.loaded, self.repo), [])
        self.assertEqual(guard.read_text(), "// uncommitted edit\n")

        guard.write_text(SOURCE.replace("10", "20"))
        git(self.repo, "commit", "-q", "-am", "move the guard")
        failures = probes.check_apply(self.loaded, self.repo)
        self.assertEqual([probe.name for probe, _ in failures], ["flip-guard", "other-guard"])

    def test_run_classifies_mutants_restores_sources_and_removes_the_copy(self):
        calls = []

        def execute(argv, cwd, log_path, timeout):
            calls.append(argv)
            mutated = "<=" in (cwd / "Sources" / "Core" / "Guard.swift").read_text()
            if "build" in argv:
                log_path.write_text("Build complete!\n")
                return 0
            pattern = argv[-1]
            log_path.write_text(f"Suite GuardTests passed\nSuite OtherTests passed\nfilter {pattern}\n")
            # Only GuardTests notices the flipped guard.
            if mutated and pattern == "GuardTests":
                log_path.write_text("✘ Test GuardTests/rejects() recorded an issue\n")
                return 1
            return 0

        outcomes = probes.run_probes(self.loaded, self.repo, work_dir=self.work, execute=execute)

        self.assertEqual([outcome.status for outcome in outcomes], ["killed", "survived"])
        self.assertIn("GuardTests/rejects()", outcomes[0].evidence)
        self.assertEqual(list(self.work.iterdir()), [])
        self.assertEqual((self.repo / "Sources" / "Core" / "Guard.swift").read_text(), SOURCE)
        self.assertEqual(calls[1][-1], "(GuardTests|OtherTests)")
        self.assertTrue(all(call[1:3] == ["--command", "swift"] for call in calls))

    def test_run_aborts_when_the_baseline_is_red_or_unmatched(self):
        for log_text, code in (("Suite GuardTests passed\n", 0), ("✘ baseline failure\n", 1)):
            def execute(argv, cwd, log_path, timeout, log_text=log_text, code=code):
                log_path.write_text(log_text)
                return 0 if "build" in argv else code

            with self.subTest(code=code), self.assertRaises(probes.InfrastructureError):
                probes.run_probes(self.loaded, self.repo, work_dir=self.work, execute=execute)
            self.assertEqual(list(self.work.iterdir()), [])

    def test_default_work_parent_avoids_private_paths_on_macos(self):
        parent = probes.default_work_parent()
        if sys.platform == "darwin":
            self.assertEqual(parent, Path.home() / "Library" / "Caches" / "codexbar-mutation-probes")
            self.assertFalse(str(parent).startswith("/private/"))
        else:
            self.assertEqual(parent, Path(tempfile.gettempdir()))

    def test_run_refuses_a_work_directory_inside_the_repository(self):
        with self.assertRaises(probes.InfrastructureError):
            probes.run_probes(self.loaded, self.repo, work_dir=self.repo / "Sources", execute=None)


if __name__ == "__main__":
    unittest.main()
