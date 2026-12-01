#!/usr/bin/env python3
"""One unchanged shared ARM64e import fixture against exact old/candidate policies."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from types import ModuleType
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "Scripts"))
import test_swift_test_native as fixtures

BASE = "ae59e4509595390808c2052d81dfbaf8058bc127"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_mercury_shared_arm64e_import_requires_exact_apple_system_root"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def check(source):
    module = ModuleType("mercury_regression_native")
    exec(compile(source, SOURCE, "exec"), module.__dict__)
    result = unittest.TestResult()
    with patch.object(fixtures, "native", module):
        fixtures.NativeTests(METHOD).run(result)
    assert not result.failures and result.testsRun == 1
    if result.errors:
        assert len(result.errors) == 1
        assert result.errors[0][1].endswith(
            "mercury_regression_native.UnsupportedRuntime: runtime-path-outside-approved-roots\n")
        return {"outcome":"incomplete", "reason":"runtime-path-outside-approved-roots"}
    return {"outcome":"pass", "assertion":"both ARM64e imports require the exact Apple/System Mercury root; Developer/Mercury remains rejected"}

before = check(before_source)
after = check(after_source)
assert before["outcome"] == "incomplete" and after["outcome"] == "pass"
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.mercury-regression/v1", "base":BASE,
    "before":before, "after":after,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Linux synthetic Mach-O fixture maps each version's exact permitted roots into owned scratch; no native API or Apple framework execution"}, sort_keys=True))
