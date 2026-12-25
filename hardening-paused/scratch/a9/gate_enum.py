import subprocess,collections,re,sys,pathlib,os
root=pathlib.Path(sys.argv[1])
src=(root/"Scripts/ci_path_gate.sh").read_text().split("<<'PY'\n",1)[1].rsplit("\nPY",1)[0]
pre=src.split("all_platforms = ",1)[1].split("\nrequired = False",1)[0]
ns={"pathlib":pathlib}
exec("all_platforms = "+pre,ns)
files=subprocess.run(["git","-C",str(root),"ls-files","-z"],capture_output=True,text=True).stdout.split("\0")[:-1]
by=collections.defaultdict(list)
for f in files:
    p,_=ns["classify"](f)
    by[",".join(sorted(p)) or "none"].append(f)
for k,v in by.items():
    print("==",k,len(v))
    c=collections.Counter((os.path.dirname(f),os.path.splitext(f)[1]) for f in v)
    if k=="none":
        for f in v:
            if not f.endswith(".md"): print("   ",f)
    else:
        for (d,e),n in sorted(c.items())[:200]: print("   ",d,e,n)
