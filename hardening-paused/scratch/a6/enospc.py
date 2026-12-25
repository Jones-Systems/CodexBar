import sys, os, errno, tempfile, shutil, hashlib, importlib.util, collections, builtins, io
from pathlib import Path
WT = Path("/tmp/claude-0/s/709415252679/scratchpad/wt/a6")
sys.dont_write_bytecode = True
src = open("/tmp/claude-0/s/709415252679/scratchpad/n6/fault.py").read()
pre = src.split("def key(frame)")[0]
exec(compile(pre, "pre", "exec"))
real = dict(open=os.open, mkdir=os.mkdir, fsync=os.fsync, replace=os.replace, rename=os.rename)
class Inj:
    n = 0; at = None; persistent = False; on = False; log = []
def wrap(name):
    def f(*a, **k):
        if Inj.on:
            create = name in ("mkdir", "fsync", "replace", "rename") or (name == "open" and a[1] & os.O_CREAT)
            if create:
                Inj.n += 1; Inj.log.append((name, str(a[0])[-50:]))
                if Inj.at is not None and (Inj.n == Inj.at or (Inj.persistent and Inj.n > Inj.at and name in ("open", "mkdir"))):
                    raise OSError(errno.ENOSPC, "No space left on device", str(a[0]))
        return real[name](*a, **k)
    return f
for name in real: setattr(os, name, wrap(name))
def run(root, at, persistent):
    target, ops, args = setup(root)
    before = inst.tree_hash(target)
    Inj.n, Inj.at, Inj.persistent, Inj.log, Inj.on = 0, at, persistent, [], True
    try:
        code = inst.execute(inst.arguments(args), ops)["status"]
    except inst.InstallError as e: code = "%s/%d" % (e.code, e.exit_code)
    except BaseException as e: code = "RAW:" + type(e).__name__
    finally: Inj.on = False
    return target, ops, before, code
target, ops, before, code = run(base/"c", None, False); total = Inj.n; print(mode, "effects", total, code)
tally = collections.Counter(); ex = {}
for pers in (False, True):
    for n in range(1, total+1):
        root = base/("r%d%s" % (n, pers)); target, ops, before, code = run(root, n, pers)
        what = Inj.log[n-1]
        if target.exists(): where = "old" if inst.tree_hash(target) == before else "new"
        else: where = "TARGET-MISSING"
        try: inst.State(target).load(ops); st = "ok"
        except inst.InstallError as e: st = e.code
        left = any(p.name.startswith(".jones-install-pre") for p in target.parent.iterdir())
        sig = (code, where, st, "running" if ops.running else "notrunning", "scratch" if left else "clean", "persistent" if pers else "single")
        tally[sig] += 1; ex.setdefault(sig, what); shutil.rmtree(root)
for s, c in tally.most_common(): print(c, s, ex[s])
shutil.rmtree(base)
