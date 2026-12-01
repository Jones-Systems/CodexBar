#!/usr/bin/env python3
"""Replay one unchanged layout contract against the exact preimage and candidate."""

import hashlib
import json
from pathlib import Path
import platform
import subprocess
import time
from types import ModuleType
import unittest

import test_swift_test_native as checks


ROOT = Path(__file__).resolve().parent.parent
PREIMAGE = "9b7a1ef81fbf333ba09118d149d86baf011e4c6f"
SOURCE = "Scripts/ci_swift_test_native.py"
CHECK = "test_distinct_arm64_variants_keep_all_dependencies_rpaths_and_full_abi"
before_source = subprocess.check_output(["git", "show", f"{PREIMAGE}:{SOURCE}"], cwd=ROOT)
before = ModuleType("native_preimage")
exec(compile(before_source, f"{PREIMAGE}:{SOURCE}", "exec"), before.__dict__)
candidate = checks.native
results = {}
try:
    for label, module in (("preimage", before), ("candidate", candidate)):
        checks.native = module
        started = time.monotonic()
        result = unittest.TestResult()
        unittest.TestSuite([checks.NativeTests(CHECK)]).run(result)
        errors = result.errors + result.failures
        results[label] = {"tests_run":result.testsRun, "seconds":time.monotonic() - started,
                          "success":result.wasSuccessful(), "subcase_errors":len(errors)}
        if label == "preimage":
            assert not result.wasSuccessful() and len(errors) == 6
            assert all("unsupported-fat-arm64-slices" in trace for _, trace in errors)
            results[label]["discriminating_failure"] = "unsupported-fat-arm64-slices"
        else:
            assert result.wasSuccessful(), "\n".join(trace for _, trace in errors)
finally:
    checks.native = candidate
record = {"preimage":PREIMAGE, "source":SOURCE, "check":CHECK,
          "check_source_sha256":hashlib.sha256(Path(checks.__file__).read_bytes()).hexdigest(),
          "preimage_source_sha256":hashlib.sha256(before_source).hexdigest(),
          "candidate_source_sha256":hashlib.sha256((ROOT / SOURCE).read_bytes()).hexdigest(),
          "platform":platform.system(), "python":platform.python_version(), "results":results}
output = Path(__file__).with_name("fat-layout-regression.json")
output.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
print(json.dumps(record, sort_keys=True))
