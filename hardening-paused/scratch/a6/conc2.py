import sys, os, tempfile, hashlib, importlib.util, shutil
from pathlib import Path
WT = Path("/tmp/claude-0/s/709415252679/scratchpad/n6/fixcopy")
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("t", WT / "Scripts/test_jones_install_app.py")
t = importlib.util.module_from_spec(spec); spec.loader.exec_module(t)
inst = t.installer
os.umask(0o022)
base = Path(tempfile.mkdtemp(prefix="conc-", dir="."))
base = base.resolve()
target = base / "Applications/CodexBar Jones.app"
ops = t.FakeOperations(); t.make_bundle(target, "135.1", False)
def args(build, *extra):
    b = t.make_bundle(base / ("s%s/CodexBar.app" % build), "135.%s" % build)
    a = t.zip_bundle(b, base / ("c%s.zip" % build))
    return inst.arguments(["--archive", str(a), "--sha256", hashlib.sha256(a.read_bytes()).hexdigest(), "--expect-revision", t.REVISION, "--target", str(target), *extra])
a2, a3 = args("2"), args("3")
p3 = args("4", "--preflight")
seen = []
orig = ops.checkpoint
def attempt(label, parsed):
    second = t.FakeOperations(); second.running = list(ops.running)
    try:
        r = inst.execute(parsed, second); seen.append((label, r["status"]))
    except inst.InstallError as e:
        seen.append((label, e.exit_code, e.code, str(e)))
    except OSError as e:
        seen.append((label, "OSError", str(e)))
def cp(phase):
    orig(phase)
    attempt("other installer during first's %s" % phase, a3)
    attempt("other preflight during first's %s" % phase, p3)
ops.checkpoint = cp
origclone = ops.clone
print(inst.execute(a2, ops)["status"])
for s in seen: print(s)
# during quit wait/launch readback (lock held, no journal)
seen.clear()
ops.checkpoint = orig
def launch(target_):
    t.FakeOperations.launch(ops, target_)
    attempt("during launch readback", a3)
ops.launch = launch
print(inst.execute(args("5"), ops)["status"]); print(seen)
shutil.rmtree(base)
