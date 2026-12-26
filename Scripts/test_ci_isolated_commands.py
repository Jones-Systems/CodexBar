#!/usr/bin/env python3
"""Exercise CI entry points with synthetic Swift commands and contained fixtures."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest.mock import patch

import ci_swift_test_by_suite as runner


ROOT = Path(__file__).resolve().parent.parent


class WorkflowSecurityTests(unittest.TestCase):
    def test_checkout_and_release_permissions(self):
        for name in ("ci", "release-cli", "upstream-monitor"):
            workflow = (ROOT / f".github/workflows/{name}.yml").read_text()
            settings, jobs = workflow.split("\njobs:\n", 1)
            if name != "upstream-monitor":
                self.assertIn("\npermissions:\n  contents: read\n", settings)
            checkouts = jobs.split("uses: actions/checkout@")[1:]
            self.assertTrue(checkouts, name)
            for checkout in checkouts:
                self.assertIn("persist-credentials: false", checkout.split("\n      - ", 1)[0], name)
            if name == "release-cli":
                self.assertEqual(jobs.count("contents: write"), 1)
                publish = jobs.split("\n  publish:\n", 1)[1].split("\n  update-homebrew-tap:", 1)[0]
                self.assertIn("contents: write", publish)
                self.assertIn("github.event_name == 'release'", publish)
                self.assertIn("gh release upload", publish)
                self.assertNotIn("actions/checkout@", publish)

    def test_commit_summaries_stay_inside_distinct_output_and_markdown_boundaries(self):
        workflow = (ROOT / ".github/workflows/upstream-monitor.yml").read_text()
        command = workflow.split("id: check\n        run: |\n", 1)[1].split("\n      - name:", 1)[0]
        fixture = """
            git() {
              case "$1" in
                symbolic-ref) echo main ;;
                rev-parse) return 0 ;;
                log) printf '%s\\n' 'abc123 fixture ```` subject' 'EOF' ;;
                *) return 1 ;;
              esac
            }
        """
        with tempfile.TemporaryDirectory(dir=runner.fixture_scratch_parent(dict(os.environ))) as root:
            output = Path(root) / "step output"
            subprocess.run(["bash", "-e", "-c", fixture + textwrap.dedent(command)], cwd=root,
                           env={"PATH": os.environ["PATH"], "GITHUB_OUTPUT": str(output)}, check=True, timeout=10)
            lines = output.read_text().splitlines()
        delimiters = set()
        for key in ("upstream_summary", "quotio_summary"):
            start = next(i for i, line in enumerate(lines) if line.startswith(key + "<<"))
            delimiter = lines[start].split("<<")[1]
            delimiters.add(delimiter)
            self.assertIn("fixture", lines[start + 1])
            self.assertNotIn("```", lines[start + 1])
            self.assertNotEqual(delimiter, "EOF")
            self.assertEqual(lines[start + 2:start + 4], ["EOF", delimiter])
        self.assertEqual(len(delimiters), 2)


class IsolatedCICommandsTests(unittest.TestCase):
    def setUp(self):
        parent = runner.fixture_scratch_parent(dict(os.environ))
        self.root = Path(tempfile.mkdtemp(prefix="ci-command-proof-", dir=parent))
        self.addCleanup(self.cleanup_fixture)
        self.workspace = self.root / "workspace"
        scripts = self.workspace / "Scripts"
        scripts.mkdir(parents=True)
        for name in ("test.sh", "ci_swift_test_by_suite.py",
                     "ci_swift_test_campaign.py", "ci_swift_test_artifact.py", "test_profiles.py", "build_jobs.py",
                     "workspace_attest.py"):
            shutil.copy2(ROOT / "Scripts" / name, scripts / name)
        (scripts / "test_profiles.json").write_text(json.dumps({
            "version": 1, "normal_providers": ["codex", "claude", "antigravity"],
            "full_only_groups": [], "mixed_full_only": [],
        }))
        helper = scripts / "build_jobs.py"
        helper.write_text(helper.read_text().replace(
            'PLATFORM = sys.platform', 'PLATFORM = "linux"'))
        tools = self.root / "tools"
        tools.mkdir()
        swift = tools / "swift"
        swift.write_text(f"#!{sys.executable}\n" + '''import json, os, pathlib, sys
parent = pathlib.Path(os.environ["CODEXBAR_TEST_SCRATCH_PARENT"])
workspace = pathlib.Path(os.environ["CODEXBAR_TEST_WORKSPACE_ROOT"])
assert parent.is_dir() and workspace in parent.parents
assert os.environ["TMPDIR"] == str(parent)
for key in ("CODEXBAR_TEST_CODEX_FILE_ISOLATION", "CODEXBAR_TEST_SESSION_FILE_ISOLATION",
            "CODEXBAR_SUPPRESS_TEST_KEYCHAIN_ACCESS"):
    assert os.environ[key] == "1", key
assert "CODEXBAR_TEST_CODEX_FILE_FIXTURES" not in os.environ
(parent / "synthetic-fixture").write_text("fixture")
with open(os.environ["CI_COMMAND_RECORD"], "a") as output:
    output.write(json.dumps({"args": sys.argv[1:], "engine": os.environ.get("CODEXBAR_PLUGIN_ENGINE"),
                             "profile": os.environ.get("CODEXBAR_TEST_PROFILE"),
                             "parent": str(parent)}) + "\\n")
if sys.argv[1:] == ["test", "list", "--skip-build"]:
    print("CodexBarTests.Synthetic/test_one()")
if "CI_COMMAND_REFUSAL" in os.environ:
    with open(parent / "refused-live-access.log", "a") as log:
        print(os.environ["CI_COMMAND_REFUSAL"], file=log)
sys.exit(int(os.environ.get("CI_COMMAND_EXIT", "0")))
''')
        swift.chmod(0o700)
        self.record = self.root / "commands.jsonl"
        self.env = {
            "PATH": str(tools) + os.pathsep + os.environ["PATH"],
            "HOME": str(self.root / "synthetic-home"),
            "PYTHONDONTWRITEBYTECODE": "1",
            "CI_COMMAND_RECORD": str(self.record),
            "CODEXBAR_TEST_CODEX_FILE_FIXTURES": "inherited grant must be removed",
            "CODEXBAR_PLUGIN_ENGINE": "inherited engine must be replaced",
        }

    def cleanup_fixture(self):
        if not runner._scratch_cleanup_safe:
            raise RuntimeError(f"Preserving CI command proof after unproved drain: {self.root}")
        shutil.rmtree(self.root)
        self.assertFalse(self.root.exists())

    def invoke(self, command):
        with (self.root / "output.log").open("w+") as output:
            with patch.dict(os.environ, self.env, clear=True):
                status = runner.run_command(command, timeout=20, stdout=output, stderr=output)
            output.seek(0)
            self.output = output.read()
        return status

    def records(self):
        return [json.loads(line) for line in self.record.read_text().splitlines()]

    def assert_owned_cleanup(self, records):
        parents = {item["parent"] for item in records}
        self.assertEqual(len(parents), 1)
        for parent in parents:
            self.assertFalse(Path(parent).exists())
        self.assertIn("removed and absence verified", self.output)
        self.assertEqual(list(self.workspace.glob(".test-fixtures-*")), [])

    def test_linux_parallel_route_builds_lists_then_executes_and_cleans_up(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("run: ./Scripts/test.sh --parallel", workflow)
        status = self.invoke([str(self.workspace / "Scripts/test.sh"), "--parallel"])
        self.assertEqual(status, 0, self.output)
        records = self.records()
        self.assertEqual([item["args"] for item in records], [
            ["build", "--build-tests", "--enable-index-store"],
            ["test", "list", "--skip-build"],
            ["test", "--skip-build", "--parallel"],
        ])
        self.assert_owned_cleanup(records)

    def test_focused_command_caps_explicit_twelve_on_macos(self):
        helper = self.workspace / "Scripts/build_jobs.py"
        helper.write_text(helper.read_text().replace('PLATFORM = "linux"', 'PLATFORM = "darwin"') +
                          '\nlock_directory = lambda: Path(' + repr(str(self.root / "lock")) + ')\n' +
                          'sample_window = lambda deadline: (Fraction(1, 5), Fraction(1, 5), 30)\n' +
                          'os.statvfs = lambda path: type("Storage", (), {"f_bavail": 20 * 1024**2, '
                          '"f_frsize": 4096})()\n' +
                          'os.cpu_count = lambda: 12\n')
        status = self.invoke([str(self.workspace / "Scripts/test.sh"), "--command", "swift", "test",
                              "--filter", "FocusedTests", "-j12"])
        self.assertEqual(status, 0, self.output)
        records = self.records()
        self.assertEqual(records[0]["args"], ["test", "--filter", "FocusedTests", "--jobs", "6",
                                               "-Xswiftc", "-num-threads", "-Xswiftc", "1"])
        self.assert_owned_cleanup(records)

    def test_borrowed_parent_is_retained_on_command_failure(self):
        parent = self.workspace / "borrowed"
        parent.mkdir()
        sibling = parent / "caller-owned"
        sibling.write_text("retain")
        self.env["CODEXBAR_TEST_SCRATCH_PARENT"] = str(parent)
        self.env["CI_COMMAND_EXIT"] = "37"
        status = self.invoke([str(self.workspace / "Scripts/test.sh"), "--command", "swift", "test", "--parallel"])
        self.assertEqual(status, 37, self.output)
        self.assertEqual(sibling.read_text(), "retain")
        self.assertEqual(self.records()[0]["parent"], str(parent))

    def test_attempt_to_reach_a_real_website_fails_a_passing_run(self):
        self.env["CI_COMMAND_REFUSAL"] = "A test asked a real website: GET https://live-access.invalid/usage."
        status = self.invoke([str(self.workspace / "Scripts/test.sh"), "--command", "swift", "test", "--parallel"])
        self.assertEqual(status, 1, self.output)
        self.assertIn(self.env["CI_COMMAND_REFUSAL"], self.output)
        self.assert_owned_cleanup(self.records())

    def test_attempt_of_an_earlier_run_in_a_borrowed_parent_is_not_counted(self):
        parent = self.workspace / "borrowed"
        parent.mkdir()
        (parent / "refused-live-access.log").write_text("earlier attempt\n")
        self.env["CODEXBAR_TEST_SCRATCH_PARENT"] = str(parent)
        status = self.invoke([str(self.workspace / "Scripts/test.sh"), "--command", "swift", "test", "--parallel"])
        self.assertEqual(status, 0, self.output)
        self.assertNotIn("earlier attempt", self.output)

    def test_command_rejects_sharding_without_launch(self):
        status = self.invoke([
            str(self.workspace / "Scripts/test.sh"), "--shard-index", "0", "--shard-count", "2",
            "--command", "swift", "test", "--parallel",
        ])
        self.assertEqual(status, 2, self.output)
        self.assertFalse(self.record.exists())
        self.assertEqual(list(self.workspace.glob(".test-fixtures-*")), [])


if __name__ == "__main__":
    unittest.main()
