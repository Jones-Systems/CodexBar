#!/usr/bin/env python3

import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest

import ci_macos_warm_inputs as probe


ROOT = Path(__file__).resolve().parents[1]


class ProducerInputTests(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory(prefix=".warm-input-fixture-", dir=ROOT)
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name).resolve()

    def collect(self, **values):
        return probe.collect(self.root, values, lambda *_: "")

    def test_cache_readback_distinguishes_blank_non_exact_and_malformed(self):
        for raw, expected in (("", "miss-or-unset"), ("false", "non-exact"), ("true", "exact"),
                              (" TRUE ", "malformed")):
            with self.subTest(raw=raw):
                result = self.collect(CACHE_MODE="warm", CACHE_HIT=raw, CACHE_OUTCOME="success")
                self.assertEqual(result["cache_match"], expected)
                self.assertEqual(result["cache_outcome"], "success")
        result = self.collect(CACHE_MODE="warm", CACHE_OUTCOME="failure")
        self.assertEqual(result["cache_match"], "miss-or-unset")
        self.assertEqual(result["cache_outcome"], "failure")

    def test_cold_absence_is_distinct_from_a_malformed_or_present_build(self):
        result = self.collect(CACHE_MODE="cold", CACHE_OUTCOME="skipped")
        self.assertEqual(result["cache_match"], "bypassed")
        self.assertEqual(result["build"]["status"], "absent")
        self.assertEqual(result["default_debug_module_cache"]["status"], "absent")
        build = self.root / ".build"
        build.symlink_to(self.root / "missing")
        self.assertEqual(self.collect()["build"]["status"], "malformed")
        build.unlink()
        (self.root / probe.MODULE_CACHE).mkdir(parents=True)
        observed = self.collect()["default_debug_module_cache"]
        self.assertEqual(observed, {"relative": probe.MODULE_CACHE, "status": "present",
                                    "canonical": str(self.root / probe.MODULE_CACHE)})

    def test_sample_hashes_and_timestamps_exclude_contents_and_refuse_links(self):
        payload = b"private fixture text"
        app, tests = (self.root / sample for sample in probe.SAMPLES)
        app.parent.mkdir(parents=True)
        app.write_bytes(payload)
        os.utime(app, ns=(1_700_000_000_000_000_000, 1_700_000_000_123_000_000))
        tests.parent.mkdir(parents=True)
        tests.symlink_to(app)
        result = self.collect(SWIFTPM_MODULECACHE_OVERRIDE="private override location")
        app_result, tests_result = result["samples"]
        self.assertEqual(app_result["mtime_ns"], app.stat().st_mtime_ns)
        self.assertEqual(app_result["sha256"], hashlib.sha256(payload).hexdigest())
        self.assertEqual(tests_result["status"], "malformed")
        self.assertTrue(result["module_cache_override_present"])
        encoded = json.dumps(result)
        self.assertNotIn(payload.decode(), encoded)
        self.assertNotIn("private override location", encoded)
        self.assertEqual(result["driver_decisions"], "not-collected")

    def test_dependency_checkout_does_not_report_the_parent_repository_head(self):
        checkout = self.root / probe.DEPENDENCY
        checkout.mkdir(parents=True)
        (checkout / "Package.swift").write_text("// fixture")
        observed = self.collect()["dependency"]
        self.assertEqual(observed["revision_status"], "unavailable")
        self.assertIsNone(observed["revision"])
        self.assertEqual(observed["manifest_sample"]["status"], "present")
        (checkout / ".git" / "refs" / "heads").mkdir(parents=True)
        (checkout / ".git" / "objects").mkdir()
        revision = "a" * 40
        (checkout / ".git" / "HEAD").write_text(f"{revision}\n")
        self.assertEqual(self.collect()["dependency"]["revision"], revision)

    def test_readback_is_manual_only_and_precedes_warm_gate_in_producer(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        producer = workflow.split("\n  swift-build-macos:\n", 1)[1].split("\n  swift-test-macos:\n", 1)[0]
        before = producer.index("Observe manual macOS producer inputs")
        gate = producer.index("Require an exact cache hit for a warm campaign")
        self.assertLess(producer.index("Restore SwiftPM build cache"), before)
        self.assertLess(gate, producer.index("Build and export macOS tests once"))
        self.assertIn("github.event_name == 'workflow_dispatch'", producer[before:gate])
        self.assertIn("steps.swift-cache.outputs.cache-hit", producer[before:gate])
        self.assertIn("steps.swift-cache.outcome", producer[before:gate])
        self.assertEqual(workflow.count("Scripts/ci_macos_warm_inputs.py"), 1)

    def test_invalid_tool_identity_is_not_echoed(self):
        result = probe.collect(self.root, {"TOOLCHAIN_ID": "private value"}, lambda *_: "private value")
        for key in ("toolchain_id", "sdk_version", "sdk_build", "sdk_path", "swift_path"):
            self.assertIsNone(result[key])


if __name__ == "__main__":
    unittest.main()
