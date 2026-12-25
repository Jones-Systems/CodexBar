import sys,random,json,datetime as dt,os,shutil
sys.argv=['x','0','0']+sys.argv[1:]
src=open('/tmp/claude-0/s/709415252679/scratchpad/n5/tools/fuzz_inc.py').read().rsplit('main()\n',1)[0]; exec(src)
R=random.Random(int(sys.argv[3])); files,tru=mk(R,dt.datetime.now(dt.timezone.utc))
H=S+'/homes/seed'; shutil.rmtree(H,ignore_errors=True)
for p,b in files.items(): os.makedirs(os.path.dirname(f'{H}/{p}'),exist_ok=True); open(f'{H}/{p}','wb').write(b)
c=cost(H); print(tru); 
days={}
for p,b in files.items():
    if '.claude' not in p: continue
    seen={}
    for l in b.decode().splitlines():
        d=json.loads(l)
        if d['type']=='assistant': seen[d['message']['id']]=(d['timestamp'],d['message']['model'],sum(d['message']['usage'].values()))
    for v in seen.values(): print(p[-14:],v)
for d in c['claude']: print(d)
