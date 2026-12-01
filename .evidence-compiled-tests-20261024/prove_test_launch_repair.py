#!/usr/bin/env python3
"""Run one unchanged source-derived launch fixture on the exact preimage/candidate."""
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

BASE = "a61c4c6c2c36e62f188d5ec0686a4c9887a37228"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_selected_test_launchers_use_only_swiftpm_environment_without_invented_plain_launch"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def check(source):
    module = ModuleType("test_launch_regression_native")
    exec(compile(source, SOURCE, "exec"), module.__dict__)
    result = unittest.TestResult()
    with patch.object(fixtures, "native", module):
        fixtures.NativeTests(METHOD).run(result)
    assert not result.failures and result.testsRun == 1
    if result.errors:
        assert len(result.errors) == 1
        assert result.errors[0][1].endswith(
            "test_launch_regression_native.UnsupportedRuntime: runtime-path-outside-approved-roots\n")
        return {"outcome":"incomplete", "reason":"runtime-path-outside-approved-roots"}
    return {"outcome":"pass", "assertion":"all three test launchers use the constructed test environment; ordinary tool stays plain"}

before = check(before_source)
after = check(after_source)
assert before["outcome"] == "incomplete" and after["outcome"] == "pass"
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.test-launch-regression/v1", "base":BASE,
    "before":before, "after":after,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Linux synthetic Mach-O fixture; no native API or real CoreDevice binary execution"}, sort_keys=True))
