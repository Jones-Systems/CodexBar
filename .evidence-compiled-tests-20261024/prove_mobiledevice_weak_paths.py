#!/usr/bin/env python3
"""One unchanged observed two-import fixture against the exact prior/candidate code."""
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

BASE = "4d88540d0960a055d881156957296c34f65826a9"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_observed_mobiledevice_weak_imports_require_both_exact_boundaries_and_recursive_hashes"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def check(source, expected_failure):
    module = ModuleType("mobiledevice_weak_paths_regression_native")
    exec(compile(source, SOURCE, "exec"), module.__dict__)
    result = unittest.TestResult()
    with patch.object(fixtures, "native", module):
        fixtures.NativeTests(METHOD).run(result)
    assert result.testsRun == 1 and not result.failures, result.failures
    if expected_failure:
        assert len(result.errors) == 1
        assert "UnsupportedRuntime: runtime-path-outside-approved-roots" in result.errors[0][1], result.errors
        return {"outcome":"rejected", "reason":"runtime-path-outside-approved-roots"}
    assert not result.errors, result.errors
    return {"outcome":"pass", "assertion":"both exact boundaries, ARM64e full/recursive hashes, changed bytes reject"}

before = check(before_source, True)
after = check(after_source, False)
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.mobiledevice-weak-paths-regression/v1", "base":BASE,
    "before":before, "after":after,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Synthetic contained Linux fixture; target presence/contents and native Mac compatibility unproved"}, sort_keys=True))
