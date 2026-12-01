#!/usr/bin/env python3
"""One unchanged shared DAG against the exact old and candidate collector source."""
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

BASE = "1c94f73676de7c4b91e08c18ac2f354a8c046702"
SOURCE = "Scripts/ci_swift_test_native.py"
METHOD = "test_shared_branching_dag_qualifies_without_raising_native_limits"
before_source = subprocess.check_output(["git", "show", BASE + ":" + SOURCE], cwd=ROOT)
after_source = (ROOT / SOURCE).read_bytes()
initial_scratch = set(ROOT.glob(".test-native-runtime-*"))

def check(source, expected_failure):
    module = ModuleType("native_context_reuse_regression")
    exec(compile(source, SOURCE, "exec"), module.__dict__)
    observed = {}
    collect = module.RuntimeClosure.collect
    def measured(collector, **kwargs):
        try:
            return collect(collector, **kwargs)
        finally:
            observed.update(collector.work() if hasattr(collector, "work") else {
                "images":len(collector.images), "resolved_edges":collector.edge_count,
                "contexts":len(collector.visited)})
    result = unittest.TestResult()
    with patch.object(fixtures, "native", module), patch.object(module.RuntimeClosure, "collect", measured):
        fixtures.NativeTests(METHOD).run(result)
    assert result.testsRun == 1 and not result.failures, result.failures
    if expected_failure:
        assert len(result.errors) == 1
        assert "UnsupportedRuntime: native-runtime-edge-budget" in result.errors[0][1], result.errors
        return {"outcome":"rejected", "reason":"native-runtime-edge-budget", "work":observed}
    assert not result.errors, result.errors
    return {"outcome":"pass", "work":observed}

before = check(before_source, True)
after = check(after_source, False)
assert set(ROOT.glob(".test-native-runtime-*")) == initial_scratch
print(json.dumps({"schema":"codexbar.native-context-reuse-regression/v1", "base":BASE,
    "before":before, "after":after,
    "before_source_sha256":hashlib.sha256(before_source).hexdigest(),
    "candidate_source_sha256":hashlib.sha256(after_source).hexdigest(),
    "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    "fixture_sha256":hashlib.sha256(Path(fixtures.__file__).read_bytes()).hexdigest(),
    "fixture":METHOD, "scratch_removed":True,
    "limitations":"Synthetic contained branching graph only; no hosted graph/native API/complete Mac qualification proof"}, sort_keys=True))
