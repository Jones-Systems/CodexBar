#!/usr/bin/env python3
"""One contained unchanged check against exact old/candidate collector sources."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from types import ModuleType, SimpleNamespace

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "Scripts"))
from test_swift_test_native import image

BASE = "c358e0ffc73c8bf9619200249d4e974e54fea86c"
PATH = "Scripts/ci_swift_test_native.py"
old_source = subprocess.check_output(["git", "show", BASE + ":" + PATH], cwd=ROOT)
candidate_source = (ROOT / PATH).read_bytes()


def check(source, directory):
    module = ModuleType("resolver_regression_native")
    exec(compile(source, PATH, "exec"), module.__dict__)
    workspace = directory / "workspace"
    build = workspace / ".build"
    xcode = directory / "Xcode.app/Contents"
    inputs = {}
    def write(path, content):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        inputs[str(path.relative_to(directory))] = hashlib.sha256(content).hexdigest()
        return path
    write(build / "ExampleTests.xctest/Contents/MacOS/ExampleTests", image(kind=8))
    expected = {}
    for name in ("First", "Second"):
        helper = write(build / name / "helper", image(
            dependencies=[(0xC, "@rpath/Shared.dylib")], rpaths=["@loader_path/lib"]))
        target = write(build / name / "lib/Shared.dylib", image(kind=6) + name.encode())
        expected[str(helper)] = str(target)
    tools = {name:write(xcode / "Developer/usr/bin" / name, image())
             for name in ("swift-package", "xctest", "swiftpm-xctest-helper")}
    host = module.Host.__new__(module.Host)
    host.budget = module.Budget()
    host.workspace, host.logical_build, host.build, host.xcode = workspace, build, build, xcode
    host.tools, host.context, host.cache_membership = tools, {"fixture":"isolated-two-launches"}, {}
    host.system = SimpleNamespace(contains=lambda path: str(path).startswith("/usr/lib/"))
    # Both versions receive the same roots. The old union incorrectly combines
    # First/lib and Second/lib; the candidate uses only the current loader chain.
    host.search_roots = (build, xcode / "Developer/Library/Frameworks")
    host.override_roots = (xcode / "Developer/Library/Frameworks", xcode / "Developer/usr/lib")
    host.test_framework_roots = (xcode / "Developer/Library/Frameworks",)
    host.test_library_roots = (xcode / "Developer/usr/lib",)
    try:
        fingerprint = host.closure()
    except module.UnsupportedRuntime as error:
        return {"outcome":"incomplete", "reason":str(error)}, inputs
    for helper, target in expected.items():
        assert {tuple(edge["targets"]) for edge in fingerprint["edges"][helper]} == {(target,)}
    return {"outcome":"pass", "assertion":"each launch resolves its own Shared.dylib"}, inputs


with tempfile.TemporaryDirectory(prefix=".resolver-regression-", dir=ROOT) as temporary:
    directory = Path(temporary)
    before, before_inputs = check(old_source, directory)
    after, after_inputs = check(candidate_source, directory)
    assert before_inputs == after_inputs
    assert before == {"outcome":"incomplete", "reason":"ambiguous-runtime-dependency"}
    assert after["outcome"] == "pass"
    result = {"schema":"codexbar.resolver-regression/v1", "base":BASE,
              "old_source_sha256":hashlib.sha256(old_source).hexdigest(),
              "candidate_source_sha256":hashlib.sha256(candidate_source).hexdigest(),
              "check_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
              "inputs":before_inputs, "before":before, "after":after,
              "environment":"Linux synthetic Mach-O files; fixed cache stub; no native API execution"}
assert not directory.exists()
result["scratch_removed"] = True
print(json.dumps(result, sort_keys=True))
