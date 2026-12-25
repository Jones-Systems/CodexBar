import io, sys, json, hashlib, contextlib, zipfile, stat, traceback
src = open("fault.py").read().split("def key(frame)")[0]
sys.argv = ["x", "install"]
exec(compile(src, "pre", "exec"))
root = base/"r"; target, ops, args = setup(root)
good = Path(args[1])
def go(label, data, sha=None):
    p = root/"x.zip"; p.write_bytes(data)
    a = list(args); a[1] = str(p); a[3] = sha or hashlib.sha256(good.read_bytes()).hexdigest()
    inst.MacOperations = lambda mode: ops
    out = io.StringIO()
    try:
        with contextlib.redirect_stdout(out): rc = inst.main(a)
        d = json.loads(out.getvalue()); print(label, "exit", rc, d["status"], d.get("code"), "|", d.get("message"))
    except BaseException as e: print(label, "TRACEBACK", type(e).__module__, type(e).__name__, e, "stdout=", repr(out.getvalue()))
data = good.read_bytes()
go("truncated download", data[:len(data)//2])
go("html error page", b"<html>404</html>" * 50)
go("one flipped byte mid file", data[:200] + bytes([data[200]^255]) + data[201:])
# symlink with corrupt deflate
z = root/"l.zip"
with zipfile.ZipFile(good) as s, zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as d:
    for i in s.infolist(): d.writestr(i, s.read(i))
    l = zipfile.ZipInfo(s.infolist()[0].filename.split("/")[0] + "/Contents/link"); l.create_system = 3; l.external_attr = (stat.S_IFLNK|0o777) << 16; l.compress_type = zipfile.ZIP_DEFLATED
    d.writestr(l, "MacOS/CodexBar" * 5)
b = bytearray(z.read_bytes())
with zipfile.ZipFile(z) as f: i = f.getinfo(l.filename); off = i.header_offset + 30 + len(l.filename.encode())
b[off] = 0xFF; b[off+1] = 0xFF
go("corrupt deflated symlink", bytes(b))
print("target intact", target.exists(), "state", inst.State(target).root.exists())
shutil.rmtree(base)
