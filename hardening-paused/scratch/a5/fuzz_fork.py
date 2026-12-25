#!/usr/bin/env python3
"""realistic live simulation: sessions append whole lines, forks copy the full history on disk, runs in between. incremental must equal fresh and truth."""
import json,os,random,shutil,subprocess,sys,datetime as dt,uuid
S='/tmp/claude-0/s/709415252679/scratchpad/n5'
def iso(t): return t.strftime('%Y-%m-%dT%H:%M:%S.')+'%03dZ'%(t.microsecond//1000)
def cost(H):
    r=subprocess.run([S+'/tools/hb',H,'cost','--provider','codex','--days','20','--format','json','--refresh'],capture_output=True,text=True)
    assert r.returncode==0,r.stderr
    p=json.loads(r.stdout)[0]
    return [(d['date'],d.get('inputTokens'),d.get('outputTokens'),d.get('cacheReadTokens'),d.get('totalTokens'),round(d.get('totalCost') or -1,9)) for d in p['daily'] if d.get('totalTokens')]
def conv(H):
    for i in range(8):
        r=subprocess.run([S+'/tools/hb',H,'cost','--provider','codex','--days','20','--format','json','--refresh'],capture_output=True,text=True)
        if json.loads(r.stdout)[0]['historyCoverageIsEstablished']: break
    else: print('NOT ESTABLISHED after 8')
    ITER.append(i); return cost(H)
ITER=[]
J=lambda d: json.dumps(d,separators=(',',':'))
class Sess:
    def __init__(s,sim,parent=None):
        R=sim.R; s.id=str(uuid.UUID(int=R.getrandbits(128),version=4)); s.sim=sim; s.own=0; t=sim.t; s.parent=parent
        s.path=f"{sim.H}/.codex/sessions/{t.strftime('%Y/%m/%d')}/rollout-{t.strftime('%Y-%m-%dT%H-%M-%S')}-{s.id}.jsonl"
        m={'id':s.id,'timestamp':iso(t),'cwd':'/nope','originator':'codex_cli_rs','cli_version':'0.99.0','source':'cli'}
        s.tot=dict(input_tokens=0,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=0); body=[]
        if parent:
            m['forked_from_id']=parent.id; s.tot=dict(parent.tot)
            # Codex copies the parent items, parent session_meta included, stamping them at fork time
            for l in parent.lines[(0 if sim.copymeta else 1):]:
                d=json.loads(l); d['timestamp']=iso(t) if sim.restamp else d['timestamp']; body.append(J(d))
        s.lines=[J({'timestamp':iso(t),'type':'session_meta','payload':m})]+body; s.written=0; s.flush()
    def flush(s):
        os.makedirs(os.path.dirname(s.path),exist_ok=True)
        with open(s.path,'a') as f: f.write(''.join(l+'\n' for l in s.lines[s.written:]))
        s.written=len(s.lines)
    def turn(s):
        R=s.sim.R
        for _ in range(R.randint(1,2)):
            t=s.sim.tick(); s.lines.append(J({'timestamp':iso(t),'type':'turn_context','payload':{'turn_id':str(uuid.UUID(int=R.getrandbits(128),version=4)),'cwd':'/nope','model':R.choice(['gpt-5.5','gpt-5.4-mini'])}}))
            for _ in range(R.randint(1,2)):
                t=s.sim.tick(2); ln=dict(input_tokens=R.randint(100,90000),output_tokens=R.randint(5,3000)); ln['cached_input_tokens']=R.randint(0,ln['input_tokens']); ln['reasoning_output_tokens']=0; ln['total_tokens']=ln['input_tokens']+ln['output_tokens']
                for z in s.tot: s.tot[z]+=ln[z]
                s.own+=ln['total_tokens']
                s.lines.append(J({'timestamp':iso(t),'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':dict(s.tot),'last_token_usage':ln,'model_context_window':258400},'rate_limits':None}}))
        s.flush()
class Sim:
    def __init__(s,seed):
        s.R=random.Random(seed); s.H=f'{S}/homes/ff{os.getpid()}'; shutil.rmtree(s.H,ignore_errors=True); os.makedirs(s.H)
        s.t=dt.datetime.now(dt.timezone.utc)-dt.timedelta(days=8); s.copymeta=s.R.random()<.5; s.restamp=s.R.random()<.8
    def tick(s,sec=None): s.t+=dt.timedelta(seconds=sec or s.R.choice([5,60,900,20000])); return s.t
bad=0; badt=0; A=int(sys.argv[1]); N=int(sys.argv[2]); keep=len(sys.argv)>3
for seed in range(A,A+N):
    sim=Sim(seed); R=sim.R; ss=[Sess(sim)]; ss[0].turn(); log=[]
    for step in range(R.randint(3,12)):
        a=R.choice(['turn','turn','turn','new','fork','fork','run','run','archive'])
        if a=='turn': R.choice(ss).turn()
        elif a=='new': sim.tick(); x=Sess(sim); ss.append(x); x.turn()
        elif a=='fork':
            sim.tick(); x=Sess(sim,R.choice(ss)); ss.append(x)
            if R.random()<.7: x.turn()
        elif a=='archive':
            x=R.choice(ss); q=f'{sim.H}/.codex/archived_sessions/{os.path.basename(x.path)}'; os.makedirs(os.path.dirname(q),exist_ok=True); os.rename(x.path,q); x.path=q
        else: cost(sim.H)
        log.append(a)
    inc=conv(sim.H)
    if keep: shutil.rmtree(f'{S}/homes/kf{seed}',ignore_errors=True); shutil.copytree(sim.H,f'{S}/homes/kf{seed}')
    shutil.rmtree(sim.H+'/.cache'); fresh=conv(sim.H); tru=sum(x.own for x in ss); ft=sum(d[4] for d in fresh)
    if inc!=fresh: bad+=1; print('SEED',seed,log,'copymeta',sim.copymeta,'restamp',sim.restamp,'\n inc  ',inc,'\n fresh',fresh,'truth',tru)
    if ft!=tru: badt+=1; print('TRUTH',seed,'fresh',ft,'truth',tru,'copymeta',sim.copymeta,'restamp',sim.restamp,log)
    shutil.rmtree(sim.H)
print('done inc!=fresh',bad,'fresh!=truth',badt)
print('max extra runs',max(ITER))
