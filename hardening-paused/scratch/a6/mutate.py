import ast, sys, shutil, subprocess, os, pathlib, tempfile
WT = pathlib.Path("/tmp/claude-0/s/709415252679/scratchpad/wt/a6")
script, test = sys.argv[1:3]; shard, n = (int(x) for x in sys.argv[3].split("/"))
work = pathlib.Path(tempfile.mkdtemp(prefix="mut-", dir="/tmp/claude-0/s/709415252679/scratchpad/n6"))
for d in ("Scripts", "WidgetExtension", "Tests/Fixtures", ".github"):
    if (WT/d).exists(): shutil.copytree(WT/d, work/d, symlinks=True)
for f in WT.iterdir():
    if f.is_file(): shutil.copy2(f, work/f.name)
src = (WT/"Scripts"/script).read_text()
def is_guard(node):
    if isinstance(node, ast.Expr) and isinstance(node.value, ast.Call):
        f = node.value.func
        name = f.attr if isinstance(f, ast.Attribute) else getattr(f, "id", "")
        return name in ("require", "exact_values", "check", "fail_unless", "_require")
    if isinstance(node, ast.If) and node.body and isinstance(node.body[-1], ast.Raise) and not node.orelse: return True
    return False
tree = ast.parse(src)
ids = [(node.lineno, node.end_lineno, "drop") for node in ast.walk(tree) if is_guard(node)]
class M(ast.NodeTransformer):
    def __init__(s, t): s.t = t
    def generic_visit(s, node):
        super().generic_visit(node); return node
    def visit(s, node):
        if is_guard(node) and (node.lineno, node.end_lineno) == s.t[:2]:
            return ast.copy_location(ast.Pass(), node)
        return super().visit(node)
ids.sort()
env = dict(os.environ, TMPDIR=str(work/"tmp")); (work/"tmp").mkdir()
base = subprocess.run(["python3","-B",str(work/"Scripts"/test)],capture_output=True,env=env,cwd=work,timeout=200)
print("baseline rc", base.returncode, "mutants", len(ids), flush=True)
surv = 0
for i, t in enumerate(ids):
    if i % n != shard: continue
    new = ast.unparse(M(t).visit(ast.parse(src)))
    (work/"Scripts"/script).write_text(new)
    try:
        r = subprocess.run(["nice","-n","5","python3","-B",str(work/"Scripts"/test),"-f"],capture_output=True,env=env,cwd=work,timeout=200).returncode
    except subprocess.TimeoutExpired: r = "timeout"
    if r == 0:
        surv += 1
        print("SURVIVED %d-%d: %s" % (t[0], t[1], " ".join(" ".join(src.splitlines()[t[0]-1:t[1]]).split())[:220]), flush=True)
print("done survivors", surv, flush=True)
shutil.rmtree(work)
