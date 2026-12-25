import ast, subprocess, os, pathlib, sys
C = pathlib.Path("clone/Scripts"); src = (C/"jones_install_app.py").read_text()
groups = {"all symlink escape guards": [131,143,148,517,521], "both launch readback guards": [905,908],
 "all target-changed guards": [812,819,1264], "identity drift": [458], "staged copy differs": [801],
 "mode-bit guards (archive+tree)": [159,176,491], "all target path guards": [94,96,98,101], "size/count bounds": [170,466,512],
 "rollback occupied guards": [858,865,871]}
for name, lines in groups.items():
    t = ast.parse(src)
    class M(ast.NodeTransformer):
        def visit_Expr(s, n): return ast.copy_location(ast.Pass(), n) if n.lineno in lines else n
    (C/"jones_install_app.py").write_text(ast.unparse(M().visit(t)))
    r = subprocess.run(["python3","-B","Scripts/test_jones_install_app.py"],cwd="clone",env=dict(os.environ,TMPDIR=os.path.abspath("tmp")),capture_output=True,text=True)
    print("%-34s %s" % (name, "SURVIVED" if r.returncode==0 else "caught: "+",".join(l.split()[1] for l in r.stderr.splitlines() if l.startswith(("FAIL:","ERROR:")))[:120]))
(C/"jones_install_app.py").write_text(src)
