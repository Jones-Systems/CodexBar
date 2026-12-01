#!/usr/bin/env python3
"""One unchanged observed alias-layout fixture against the exact prior and candidate source."""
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

BASE = "05519fd74561d16156f81de7b19ea9cad8f3485d"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_observed_mobiledevice_alias_has_complete_recursive_fingerprint_without_context_mutation"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def check(source, expected_failure):
    module = ModuleType("mobiledevice_fixed_alias_regression_native")
    exec(compile(source, SOURCE, "exec"), module.__dict__)
    result = unittest.TestResult()
    with patch.object(fixtures, "native", module):
        fixtures.NativeTests(METHOD).run(result)
    assert result.testsRun == 1 and not result.failures
    if expected_failure:
        assert len(result.errors) == 1
        assert "UnsupportedRuntime: runtime-symlink-escapes-root" in result.errors[0][1], result.errors
        return {"outcome":"rejected", "reason":"runtime-symlink-escapes-root"}
    assert not result.errors, result.errors
    return {"outcome":"pass", "assertion":"exact relative alias, recursive hashes, actual alias binding, unchanged host context"}

before = check(before_source, True)
after = check(after_source, False)
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.mobiledevice-alias-activation-regression/v1", "base":BASE,
    "before":before, "after":after,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Synthetic contained Linux fixture; not native Mac API or actual binary-content compatibility proof"}, sort_keys=True))
