#!/usr/bin/env python3
"""Unchanged observed-form regression and unchanged ordinary-path equivalence."""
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

BASE = "6b0ee22549375c2397af8d2085020aae1b95230d"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_observed_compiler_parent_suffix_matches_actual_filesystem_resolution"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def module(source):
    value = ModuleType("native_rpath_parent_regression")
    exec(compile(source, SOURCE, "exec"), value.__dict__)
    return value

before_module, after_module = module(before_source), module(after_source)

def observed(value, rejected):
    result = unittest.TestResult()
    with patch.object(fixtures, "native", value):
        fixtures.NativeTests(METHOD).run(result)
    assert result.testsRun == 1 and not result.failures, result.failures
    if rejected:
        assert len(result.errors) == 1
        assert "UnsupportedRuntime: unsafe-rpath-dependency" in result.errors[0][1], result.errors
        return {"outcome":"rejected", "reason":"unsafe-rpath-dependency"}
    assert not result.errors, result.errors
    return {"outcome":"pass", "reference":"actual raw-path realpath/stat and whole-file SHA256"}

before = observed(before_module, True)
after = observed(after_module, False)
fixture = fixtures.NativeTests()
fixture.setUp()
try:
    with patch.object(fixtures, "native", before_module):
        host, paths = fixture.shared_rpath_layout()
        fixture.write(str((paths["first"] / "Choice.dylib").relative_to(fixture.root)), fixtures.image(kind=6))
        original = host.closure(include_build=False)
    with patch.object(fixtures, "native", after_module):
        host, paths = fixture.shared_rpath_layout()
        current = host.closure(include_build=False)
    after_module.same_native_fingerprint(original, current)
    ordinary = {"outcome":"exact full fingerprint equality", "images":len(current["entries"]),
                "normalization":False}
finally:
    fixture.doCleanups()
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.native-rpath-parent-regression/v1", "base":BASE,
    "before":before, "after":after, "ordinary_rpath_reference":ordinary,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Contained Linux filesystem/parser contracts only; no Mac native API/layout, full closure or qualification proof"}, sort_keys=True))
