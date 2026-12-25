import re, sys, shutil, subprocess, os, pathlib, tempfile
WT = pathlib.Path("/tmp/claude-0/s/709415252679/scratchpad/wt/a6")
script, tests = sys.argv[1], sys.argv[2:]
work = pathlib.Path(tempfile.mkdtemp(prefix="mutsh-", dir="/tmp/claude-0/s/709415252679/scratchpad/n6"))
for d in ("Scripts", "WidgetExtension", ".github"): shutil.copytree(WT/d, work/d, symlinks=True)
for f in WT.iterdir():
    if f.is_file(): shutil.copy2(f, work/f.name)
subprocess.run(["git","init","-q"],cwd=work)
lines = (WT/"Scripts"/script).read_text().splitlines(keepends=True)
env = dict(os.environ, TMPDIR=str(work/"tmp")); (work/"tmp").mkdir()
def run():
    for t in tests:
        cmd = (["python3","-B"] if t.endswith(".py") else ["bash"]) + ["Scripts/"+t] + (["-f"] if t.endswith(".py") else [])
        try:
            r = subprocess.run(cmd,cwd=work,env=env,capture_output=True,timeout=120).returncode
        except subprocess.TimeoutExpired: return "timeout"
        if r: return r
    return 0
print("== %s baseline" % script, run(), flush=True); n = s = 0
for i, l in enumerate(lines):
    m = re.sub(r"\b(exit|return) [1-9][0-9]*\b", ":", l)
    if m == l or l.lstrip().startswith("#"): continue
    n += 1
    (work/"Scripts"/script).write_text("".join(lines[:i]+[m]+lines[i+1:]))
    if run() == 0: s += 1; print("SURVIVED %d: %s" % (i+1, l.strip()[:170]), "| prev:", lines[i-1].strip()[:120], flush=True)
print("mutants", n, "survived", s, flush=True); shutil.rmtree(work)
