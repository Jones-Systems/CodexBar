#!/usr/bin/env python3
"""One unchanged escaped-alias fixture; both versions must retain rejection."""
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

BASE = "d2e395c15f7843cba9399f050297c0dfbc806c23"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_mobiledevice_escape_retains_canonical_and_first_alias_without_admission"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def check(source, missing):
    module = ModuleType("mobiledevice_diagnostic_regression_native")
    exec(compile(source, SOURCE, "exec"), module.__dict__)
    result = unittest.TestResult()
    with patch.object(fixtures, "native", module):
        fixtures.NativeTests(METHOD).run(result)
    assert not result.errors and result.testsRun == 1
    if missing:
        assert len(result.failures) == 1
        assert "AssertionError: 'location' not found in " in result.failures[0][1]
        return {"outcome":"missing-diagnostic", "escape":"rejected", "reason":"canonical/alias metadata absent"}
    assert not result.failures
    return {"outcome":"pass", "escape":"rejected", "assertion":"bounded canonical/first-alias evidence without target hash or admission"}

before = check(before_source, True)
after = check(after_source, False)
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.mobiledevice-diagnostic-regression/v1", "base":BASE,
    "before":before, "after":after,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Synthetic Linux alias fixture, not actual runner MobileDevice metadata or native API proof; no roots/aliases admitted"}, sort_keys=True))
