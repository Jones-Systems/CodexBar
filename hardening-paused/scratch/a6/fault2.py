"""Raise SIGTERM at every distinct (stack, line) reached inside jones_install_app.py and check invariants."""
import sys, os, json, signal, tempfile, shutil, hashlib, importlib.util, collections, traceback
from pathlib import Path
WT = Path("/tmp/claude-0/s/709415252679/scratchpad/wt/a6")
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("t", WT / "Scripts/test_jones_install_app.py")
t = importlib.util.module_from_spec(spec); spec.loader.exec_module(t)
inst = t.installer
SRC = str(WT / "Scripts/jones_install_app.py")
os.umask(0o022)
mode = sys.argv[1]
base = Path(tempfile.mkdtemp(prefix="fault-", dir="/tmp/claude-0/s/709415252679/scratchpad/n6"))

def setup(root):
    root.mkdir()
    target = root / "Applications/CodexBar Jones.app"
    ops = t.FakeOperations()
    t.make_bundle(target, "135.1", False)
    if mode in ("install2", "prune", "restore", "install2prune"):
        b = t.make_bundle(root / "s1/CodexBar.app", "135.2")
        a = t.zip_bundle(b, root / "c1.zip")
        inst.execute(inst.arguments(["--archive", str(a), "--sha256", hashlib.sha256(a.read_bytes()).hexdigest(), "--expect-revision", t.REVISION, "--target", str(target)]), ops)
    b = t.make_bundle(root / "s2/CodexBar.app", "135.9")
    a = t.zip_bundle(b, root / "c2.zip")
    if mode in ("install", "install2", "install2prune"):
        args = ["--archive", str(a), "--sha256", hashlib.sha256(a.read_bytes()).hexdigest(), "--expect-revision", t.REVISION, "--target", str(target)]
        if mode == "install2prune": args.append("--prune-after-verify")
    elif mode == "prune":
        args = ["--prune-previous", "--target", str(target)]
    else:
        args = ["--restore", "--target", str(target)]
    return target, ops, args

def key(frame):
    out = []
    f = frame
    while f is not None:
        if f.f_code.co_filename == SRC:
            out.append((f.f_code.co_name, f.f_lineno))
        f = f.f_back
    return tuple(out)

def run(root, fire_at=None, collect=None):
    target, ops, args = setup(root)
    before = inst.tree_hash(target)
    fired = [False]
    def tracer(frame, event, arg):
        if frame.f_code.co_filename != SRC:
            return None
        if event == "line":
            k = key(frame)
            if collect is not None:
                collect.setdefault(k, len(collect))
            elif not fired[0] and k == fire_at:
                fired[0] = True
                sys.settrace(None)
                f = frame
                while f: f.f_trace = None; f = f.f_back
                signal.raise_signal(signal.SIGTERM)
        return tracer
    parsed = inst.arguments(args)
    result = None
    import io, contextlib
    try:
        with inst.cancellation_handlers():
            sys.settrace(tracer)
            try:
                result = inst.execute(parsed, ops)
            finally:
                sys.settrace(None)
        code = result["status"]
    except inst.InstallError as e:
        code = e.code + ("+scratch" if "scratch_cleanup_error" in e.details else "")
    except BaseException as e:
        code = "RAW:" + type(e).__name__ + ":" + str(e)[:80]
    return target, ops, before, code, fired[0]

points = {}
target, ops, before, code, _ = run(base / "collect", collect=points)
assert code in ("installed", "pruned", "restored"), code
after_hash = inst.tree_hash(target)
print(mode, "points", len(points), "baseline", code)
shutil.rmtree(base / "collect")
tally = collections.Counter(); examples = {}
i_, n_ = map(int, os.environ.get("SHARD", "0/1").split("/"))
for n, k in [(n, k) for n, k in enumerate(points) if n % n_ == i_]:
    root = base / ("r%d" % n)
    target, ops, before, code, fired = run(root, fire_at=k)
    state = inst.State(target)
    leftovers = [p.name for p in target.parent.iterdir() if p.name.startswith(".jones-install-preflight")]
    if not target.exists():
        where = "TARGET-MISSING"
    else:
        h = inst.tree_hash(target)
        where = "old" if h == before else "new"
    try:
        m = state.load(ops); st = "ok"
    except inst.InstallError as e:
        st = e.code
    except OSError as e:
        st = "OSError"
    running = "running" if ops.running else "notrunning"
    sig = (code, where, st, running, "scratch-left" if leftovers else "clean", "fired" if fired else "notfired")
    tally[sig] += 1
    examples.setdefault(sig, k)
    shutil.rmtree(root)
for sig, c in tally.most_common():
    print(c, sig, " <- ".join("%s:%d" % x for x in examples[sig][:5]))
shutil.rmtree(base)
