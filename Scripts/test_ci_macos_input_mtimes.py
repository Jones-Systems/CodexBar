#!/usr/bin/env python3

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import ci_macos_input_mtimes as mtimes


ROOT = Path(__file__).resolve().parents[1]
OLD_NS = 1_700_000_000_123_456_789
ENVIRONMENT = {"CODEXBAR_TEST_TOOLCHAIN_ID": "toolchain-a", "DEVELOPER_DIR": "/Xcode",
               "CODEXBAR_TEST_PROFILE": "normal"}


def runner(command):
    return "fake " + " ".join(command[1:])


class InputMtimeTests(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory(prefix=".input-mtime-fixture-", dir=ROOT)
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name).resolve()
        (self.root / "Scripts").mkdir()
        for name in ("test_profiles.py", "test_profiles.json"):
            shutil.copy2(ROOT / "Scripts" / name, self.root / "Scripts" / name)
        (self.root / "Sources").mkdir()
        for name in ("A.swift", "B.swift", "C.swift"):
            (self.root / "Sources" / name).write_text(f"// {name}\n")
        (self.root / "Package.swift").write_text("// package\n")
        (self.root / ".gitignore").write_text(".build/\n")
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run(["git", "-C", str(self.root), "add", "."], check=True)
        (self.root / ".build").mkdir()
        for path in self.sources():
            os.utime(path, ns=(OLD_NS, OLD_NS))

    def sources(self):
        return [self.root / "Sources" / name for name in ("A.swift", "B.swift", "C.swift")]

    def record(self, environment=ENVIRONMENT):
        return mtimes.record(self.root, dict(environment), runner)

    def restore(self, environment=ENVIRONMENT):
        return mtimes.restore(self.root, dict(environment), runner)

    def fresh_checkout(self):
        for path in self.sources():
            os.utime(path)  # A fresh checkout gives every file a new mtime.

    def test_identical_files_regain_recorded_mtimes(self):
        self.assertEqual(self.record()["status"], "recorded")
        self.fresh_checkout()
        receipt = self.restore()
        self.assertEqual(receipt["status"], "restored")
        self.assertEqual(receipt["applied"], 3)
        self.assertTrue(all(path.stat().st_mtime_ns == OLD_NS for path in self.sources()))

    def test_edited_new_and_renamed_files_keep_checkout_mtimes(self):
        self.record()
        self.fresh_checkout()
        a, b, c = self.sources()
        a.write_text("// edited A\n")
        b.write_text("// b.swift\n")  # Same size, different bytes.
        c.rename(self.root / "Sources" / "Renamed.swift")
        (self.root / "Sources" / "New.swift").write_text("// new\n")
        subprocess.run(["git", "-C", str(self.root), "add", "-A"], check=True)
        receipt = self.restore()
        self.assertEqual((receipt["applied"], receipt["changed"], receipt["new"]), (0, 2, 2))
        for path in (a, b, self.root / "Sources" / "Renamed.swift", self.root / "Sources" / "New.swift"):
            self.assertNotEqual(path.stat().st_mtime_ns, OLD_NS, path)

    def test_dependency_checkout_sources_regain_truncated_mtimes(self):
        checkout = self.root / ".build" / "checkouts" / "swift-log" / "Sources"
        checkout.mkdir(parents=True)
        (checkout.parent / ".git").mkdir()
        (checkout.parent / ".git" / "HEAD").write_text("ref\n")
        source, edited = checkout / "Logging.swift", checkout / "Edited.swift"
        for path in (source, edited):
            path.write_text("// dependency\n")
            os.utime(path, ns=(OLD_NS, OLD_NS))
        self.record()
        manifest = json.loads((self.root / mtimes.MANIFEST).read_text())
        self.assertNotIn(".build/checkouts/swift-log/.git/HEAD", [entry[0] for entry in manifest["entries"]])
        truncated = OLD_NS - OLD_NS % 1_000_000_000  # An archiver dropped sub-second precision.
        for path in (source, edited):
            os.utime(path, ns=(truncated, truncated))
        edited.write_text("// dependency changed\n")
        receipt = self.restore()
        self.assertEqual(source.stat().st_mtime_ns, OLD_NS)
        self.assertNotEqual(edited.stat().st_mtime_ns, OLD_NS)
        self.assertEqual(receipt["changed"], 1)

    def test_binding_drift_applies_nothing(self):
        self.record()
        for key, value in (("CODEXBAR_TEST_TOOLCHAIN_ID", "toolchain-b"), ("DEVELOPER_DIR", "/Other"),
                           ("CODEXBAR_TEST_PROFILE", "full")):
            with self.subTest(key=key):
                self.fresh_checkout()
                receipt = self.restore({**ENVIRONMENT, key: value})
                self.assertEqual(receipt["status"], "refused")
                self.assertEqual(receipt["applied"], 0)
                self.assertTrue(all(path.stat().st_mtime_ns != OLD_NS for path in self.sources()))
        self.fresh_checkout()
        (self.root / "Package.swift").write_text("// changed package\n")
        receipt = self.restore()
        self.assertEqual((receipt["status"], receipt["drift"]), ("refused", ["package_swift_sha256"]))

    def test_build_command_disables_index_store_and_invalidates_stale_records(self):
        self.assertEqual(mtimes.BUILD_COMMAND, "swift build --build-tests --disable-index-store")
        self.record()
        manifest = json.loads((self.root / mtimes.MANIFEST).read_text())
        self.assertEqual(manifest["binding"]["build_command"], mtimes.BUILD_COMMAND)
        manifest["binding"]["build_command"] = "swift build --build-tests"
        (self.root / mtimes.MANIFEST).write_text(json.dumps(manifest))
        self.fresh_checkout()
        receipt = self.restore()
        self.assertEqual((receipt["status"], receipt["drift"]), ("refused", ["build_command"]))
        self.assertEqual(receipt["applied"], 0)
        self.assertTrue(all(path.stat().st_mtime_ns != OLD_NS for path in self.sources()))

    def test_future_record_and_malformed_manifest_are_refused(self):
        self.record()
        manifest = json.loads((self.root / mtimes.MANIFEST).read_text())
        future = next(entry for entry in manifest["entries"] if entry[0] == "Sources/A.swift")
        future[3] = 2 ** 62
        (self.root / mtimes.MANIFEST).write_text(json.dumps(manifest))
        self.fresh_checkout()
        receipt = self.restore()
        self.assertEqual((receipt["applied"], receipt["changed"]), (2, 1))
        for bad in ("{", json.dumps({**manifest, "schema": "other"}),
                    json.dumps({**manifest, "entries": [["../escape", "0" * 64, 1, 1]]})):
            with self.subTest(bad=bad[:20]):
                (self.root / mtimes.MANIFEST).write_text(bad)
                self.assertEqual(self.restore()["status"], "refused")

    def test_missing_build_or_record_is_a_noop(self):
        self.assertEqual(self.restore()["status"], "no-record")
        (self.root / ".build").rmdir()
        self.assertEqual(self.restore()["status"], "no-build")
        with self.assertRaises(ValueError):
            self.record()


if __name__ == "__main__":
    unittest.main()
