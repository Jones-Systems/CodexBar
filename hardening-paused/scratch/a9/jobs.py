import json,sys,datetime as d
def t(x): return d.datetime.fromisoformat(x.replace('Z','+00:00')) if x else None
for f in sys.argv[1:]:
    J=json.load(open(f))['jobs']
    print('##',f)
    for j in sorted(J,key=lambda j:j['started_at'] or ''):
        c,s,e=t(j['created_at']),t(j['started_at']),t(j['completed_at'])
        print(f"{j['name']:48} {j['conclusion']:9} queue={(s-c).total_seconds() if s else -1:6.0f} run={(e-s).total_seconds() if e else -1:6.0f}  {j['started_at']} {j['completed_at']}")
