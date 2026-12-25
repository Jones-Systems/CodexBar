import ast, subprocess, os, pathlib
C = pathlib.Path("Scripts/jones_install_app.py"); src = C.read_text()
codes = {"Installed process did not survive": "readback", "Staged bundle does not match": "staged_copy", "Archive contains unsafe permission": "privileged_modes", "Use an absolute target without": "unsafe_target", "The target must name one": "unsafe_target", "Choose an application directory outside": "unsafe_target", "Choose a permanent writable": "unsafe_target"}
for text, test in codes.items():
    class M(ast.NodeTransformer):
        def visit_Expr(s, n): return ast.copy_location(ast.Pass(), n) if text in (ast.get_source_segment(src, n) or "").replace('"\n            "', "") and "require(" in ast.get_source_segment(src, n)[:8] else n
    C.write_text(ast.unparse(M().visit(ast.parse(src))))
    r = subprocess.run(["python3","-B","Scripts/test_jones_install_app.py","-k",test],capture_output=True,text=True)
    print("%-42s %s" % (text, "SURVIVED" if r.returncode == 0 else "caught"))
C.write_text(src)
