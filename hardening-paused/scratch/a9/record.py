import re,json,glob,collections,statistics as st,sys,os
sys.path.insert(0,'Scripts'); sys.dont_write_bytecode=True
import ci_swift_test_campaign as c
R='/tmp/claude-0/s/709415252679/scratchpad/n9/runs/'
obs=collections.defaultdict(list); inv=set(); runs=0; exec_=[]
disp={}  # display name -> suite type
for p in [*glob.glob('Tests/**/*.swift',recursive=True),*glob.glob('TestsLinux/**/*.swift',recursive=True)]:
    for m in re.finditer(r'@Suite\(\s*"([^"]+)"[^)]*\)[^{]*?(?:struct|class|enum|actor) (\w+)',open(p).read(),re.S): disp[m[1]]=m[2]
latest=None
for f in sorted(glob.glob(R+'t-*.log')):
    t=open(f,errors='replace').read(); sel=None
    for m in re.finditer(r'Swift test evidence: (\{.*\})',t):
        d=json.loads(m[1])
        if d.get('event')=='selection': sel=[n for g in d['groups'] for n in g]
    if sel and len(sel)<10: continue
    if not sel: print('no selection',f); continue
    runs+=1; inv|=set(sel); by={n.split('.',1)[1]:n for n in sel}
    got=collections.defaultdict(float)
    for m in re.finditer(r'Suite (?:"([^"]+)"|(\S+)) (?:passed|failed) after ([0-9.]+) seconds',t):
        n=disp.get(m[1],m[1]) if m[1] else m[2]
        if n in by: got[by[n]]+=float(m[3])*1000
    for m in re.finditer(r"Test Suite '(\w+)' (?:passed|failed)[^\n]*\n[^\n]*?Executed \d+ tests?[^\n]*?in ([0-9.]+) \(",t):
        if m[1] in by: got[by[m[1]]]+=float(m[2])*1000
    for m in re.finditer(r'Test (?:"([^"]+)"|(\w+\(\))) (?:with \d+ test cases? )?(?:passed|failed) after ([0-9.]+) seconds',t):
        for k in ((f'`{m[1]}`()' if m[1] else m[2]),):
            if k in by: got[by[k]]+=float(m[3])*1000
    miss=[n for n in sel if n not in got]
    print(os.path.basename(f),len(sel),'selected; unmatched',len(miss),miss[:6])
    for n,v in got.items(): obs[n].append(v)
W=json.load(open('Scripts/test_shard_weights.json')); old=W['selection_milliseconds']
new={n:max(0,round(st.median(obs[n]))) for n in sorted(obs)}
json.dump({**W,'selection_milliseconds':new},open('/tmp/claude-0/s/709415252679/scratchpad/n9/weights.candidate.json','w'),indent=2,sort_keys=True)
names=sorted(inv); print('inventory',len(names),'recorded',len(new),'gone',[n for n in old if n not in inv][:5])
groups=[names[i:i+24] for i in range(0,len(names),24)]
ov=W['group_overhead_milliseconds']
true=c.group_costs(groups,(new,ov))
for label,w in(('current weights',(old,ov)),('re-recorded',(new,ov))):
    a=c.shard_assignment(groups,2,w); l=[sum(true[i] for i in range(len(groups)) if a[i]==s)/1000 for s in(0,1)]
    print(f'{label}: shards {l[0]:.1f}/{l[1]:.1f} s, slowest {max(l):.1f}')
# effect of fixing the /exit fakes: cap the affected tests' suites by subtracting per-reset waits is unproven; model by recorded pre-#113 cost
slow={'ClaudeCLISessionTests':1916,'TTYIntegrationTests':4163,'ClaudeDirectUsageFallbackTests':903}
n2=dict(new)
for k,v in slow.items(): n2['CodexBarTests.'+k]=v
t2=c.group_costs(groups,(n2,ov)); a=c.shard_assignment(groups,2,(n2,ov)); print('if 3 suites return to recorded cost and weights follow:',[round(sum(t2[i] for i in range(len(groups)) if a[i]==s)/1000,1) for s in(0,1)])
costs=c.group_costs(groups,(new,ov)); rr=[sum(costs[i] for i in range(len(groups)) if i%2==s) for s in(0,1)]
print('groups',len(groups),'round robin',rr,'suites named:',{k:new.get('CodexBarTests.'+k) for k in slow})
