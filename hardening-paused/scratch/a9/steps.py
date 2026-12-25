import json,sys,datetime as d,collections
def t(x): return d.datetime.fromisoformat(x.replace('Z','+00:00')) if x else None
want=sys.argv[1]; table=collections.OrderedDict(); runs=sys.argv[2:]
for f in runs:
    for j in json.load(open(f))['jobs']:
        if j['name'].startswith(want) and j['conclusion']!='skipped':
            for s in j['steps']:
                if s['started_at'] and s['completed_at']:
                    sec=(t(s['completed_at'])-t(s['started_at'])).total_seconds()
                    table.setdefault(s['name'],{})[f+j['name'][-7:]]=sec
keys=sorted({k for v in table.values() for k in v})
print(keys)
for n,v in table.items():
    if max(v.values())>=2: print(f"{n[:60]:60}"," ".join(f"{v.get(k,-1):5.0f}" for k in keys))
