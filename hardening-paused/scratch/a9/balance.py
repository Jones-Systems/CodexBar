import sys,re,json,glob,statistics as st,collections
sys.path.insert(0,'/tmp/claude-0/s/709415252679/scratchpad/wt/a9/Scripts')
import ci_swift_test_campaign as C
W=C.load_shard_weights()
# build selection list from the newest build log discovery
ids=None
for r in ('51741063174','51736440082'):
    for line in open(f'runs/build-{r}.log',errors='replace'):
        if '"event": "discovery"' in line and '"test_ids"' in line:
            d=json.loads(line[line.index('{'):]); ids=d['test_ids']; break
    if ids: print('discovery from',r,len(ids)); break
names=sorted({C.selection_name(i) for i in ids})
print('selections',len(names),'unrecorded',sum(n not in W[0] for n in names),'recorded but gone',sum(n not in names for n in W[0]))
groups=[names[i:i+24] for i in range(0,len(names),24)]
obs=json.load(open('observed.json'))
def cost(n):
    k=n.split('.',1)[1]
    return obs.get(k, 0)
real=[sum(cost(n) for n in g) for g in groups]
asg=C.shard_assignment(groups,2,W)
print('current packing, observed ms per shard',[round(sum(r for r,a in zip(real,asg) if a==s)) for s in (0,1)])
pred=C.group_costs(groups,W)
print('current packing, predicted per shard',[round(sum(r for r,a in zip(pred,asg) if a==s)) for s in (0,1)])
new=({n:int(round(cost(n))) for n in names},W[1])
asg2=C.shard_assignment(groups,2,new)
print('re-recorded packing',[round(sum(r for r,a in zip(real,asg2) if a==s)) for s in (0,1)])
print('groups',len(groups),'max group',max(real))
miss=[n for n in names if n.split('.',1)[1] not in obs]; print('no observation',len(miss),miss[:12])
