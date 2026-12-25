import re,sys,json,glob,collections
W=json.load(open('/tmp/claude-0/s/709415252679/scratchpad/wt/a9/Scripts/test_shard_weights.json'))
sel=W['selection_milliseconds']
byname=collections.defaultdict(list)
for k in sel: byname[k.split('.',1)[1]].append(k)
obs=collections.defaultdict(list)
for f in glob.glob('runs/t-*.log'):
    txt=open(f,errors='replace').read()
    if 'swift-test' not in txt: pass
    for m in re.finditer(r'Suite (\S+) (?:passed|failed) after ([0-9.]+) seconds',txt):
        obs[m[1]].append(float(m[2])*1000)
import statistics as st
rows=[]
for n,v in obs.items():
    rec=sum(sel[k] for k in byname.get(n,[]))if n in byname else None
    rows.append((st.median(v)-(rec or 0),n,st.median(v),rec,len(v),min(v),max(v)))
rows.sort(reverse=True)
for r in rows[:25]: print(f"{r[1]:52} median={r[2]:8.0f} recorded={r[3]} n={r[4]} min={r[5]:.0f} max={r[6]:.0f}")
print('...decreases')
for r in rows[-12:]: print(f"{r[1]:52} median={r[2]:8.0f} recorded={r[3]} n={r[4]}")
print(len(obs), sum(st.median(v) for v in obs.values())/1000)
json.dump({n:st.median(v) for n,v in obs.items()},open('observed.json','w'))
