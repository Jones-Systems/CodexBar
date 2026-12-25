#!/usr/bin/env python3
"""incremental (append in random chunks, run between) must equal a fresh scan. fuzz_inc.py SEED0 N"""
import json,os,random,shutil,subprocess,sys,datetime as dt,uuid
S='/tmp/claude-0/s/709415252679/scratchpad/n5'
def iso(t): return t.astimezone(dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.')+'%03dZ'%(t.microsecond//1000)
def cost(H,refresh=True,args=()):
    r=subprocess.run([S+'/tools/hb',H,'cost','--provider','both','--days','20','--format','json']+(['--refresh'] if refresh else [])+list(args),capture_output=True,text=True)
    if r.returncode: raise SystemExit('rc %d %s'%(r.returncode,r.stderr[:500]))
    out={}
    for p in json.loads(r.stdout):
        out[p['provider']]=[(d['date'],d.get('inputTokens'),d.get('outputTokens'),d.get('cacheReadTokens'),d.get('totalTokens'),round(d.get('totalCost') or 0,9),sorted((m['modelName'],round(m.get('cost') or -1,9)) for m in d.get('modelBreakdowns',[]))) for d in p['daily']]
        out[p['provider']+'_proj']=sorted((x.get('path') or '',x.get('totalTokens') or 0,round(x.get('totalCost') or x.get('totalCostUSD') or 0,9)) for x in p.get('projects',[]))
    return out
def cost2(H,a): subprocess.run([S+'/tools/hb',H,'cost','--provider','both','--format','json','--refresh',*a],capture_output=True)
def mk(R,now):
    """returns dict path->bytes, plus truth"""
    files={}; tru={'claude':0,'codex':0}
    uid=lambda: str(uuid.UUID(int=R.getrandbits(128),version=4))
    for i in range(R.randint(1,4)):
        sid=uid(); t=now-dt.timedelta(days=R.random()*9+4); ls=[]
        for k in range(R.randint(1,8)):
            t+=dt.timedelta(seconds=R.choice([3,40,4000,30000]))
            mid='msg_'+uid()[:12]; rid='req_'+uid()[:12]; m=R.choice(['claude-opus-4-8','claude-sonnet-4-6','claude-haiku-4-5','claude-opus-9'])
            u=dict(input_tokens=R.randint(0,50),cache_creation_input_tokens=R.randint(0,9000),cache_read_input_tokens=R.randint(0,150000),output_tokens=R.randint(1,3000))
            n=R.randint(1,3)
            for j in range(n):
                uu=dict(u)
                if j<n-1: uu['output_tokens']=max(1,u['output_tokens']*(j+1)//(n+1))
                ls.append(json.dumps({'type':'assistant','timestamp':iso(t),'sessionId':sid,'isSidechain':False,'cwd':'/p','requestId':rid,'uuid':uid(),'message':{'id':mid,'model':m,'role':'assistant','usage':uu,'content':[{'type':'text','text':'x'*R.randint(0,200)+'é漢'}]}},ensure_ascii=R.random()<.5,separators=(',',':')))
                if R.random()<.5: ls.append(json.dumps({'type':'user','timestamp':iso(t),'sessionId':sid,'message':{'role':'user','content':'y'*R.randint(0,3000)}},separators=(',',':')))
            tru['claude']+=sum(u.values())
        files[f'.claude/projects/-p{i%2}/{sid}.jsonl']=('\n'.join(ls)+'\n').encode()
    sids=[]
    for i in range(R.randint(1,4)):
        sid=uid(); t=now-dt.timedelta(days=R.random()*9+4); start=t; ls=[]
        ls.append({'timestamp':iso(t),'type':'session_meta','payload':{'id':sid,'timestamp':iso(t),'cwd':'/nope%d'%(i%2),'originator':'codex_cli_rs','cli_version':'0.99.0','source':'cli'}})
        tot=dict(input_tokens=0,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=0)
        for k in range(R.randint(1,8)):
            t+=dt.timedelta(seconds=R.choice([3,40,4000,30000])); m=R.choice(['gpt-5.5','gpt-5.4-mini','gpt-9-unknown'])
            ls.append({'timestamp':iso(t),'type':'turn_context','payload':{'turn_id':uid(),'cwd':'/nope%d'%(i%2),'model':m}})
            for q in range(R.randint(1,3)):
                t+=dt.timedelta(seconds=2)
                ln=dict(input_tokens=R.randint(100,300000),output_tokens=R.randint(5,3000)); ln['cached_input_tokens']=R.randint(0,ln['input_tokens']); ln['reasoning_output_tokens']=R.randint(0,ln['output_tokens']); ln['total_tokens']=ln['input_tokens']+ln['output_tokens']
                for z in tot: tot[z]+=ln[z]
                ev={'timestamp':iso(t),'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':dict(tot),'last_token_usage':ln,'model_context_window':258400},'rate_limits':None}}
                ls.append(ev)
                if R.random()<.3: ls.append(ev)
                if R.random()<.3: ls.append({'timestamp':iso(t),'type':'response_item','payload':{'type':'message','role':'user','content':[{'type':'input_text','text':'z"\\'*R.randint(0,2000)}]}})
                tru['codex']+=ln['total_tokens']
        files['.codex/sessions/'+start.strftime('%Y/%m/%d')+'/rollout-%s-%s.jsonl'%(start.strftime('%Y-%m-%dT%H-%M-%S'),sid)]=('\n'.join(json.dumps(l,separators=(',',':')) for l in ls)+'\n').encode()
    return files,tru
def mutate(R,H,files,pos,log):
    """delete / archive / rewrite / truncate / touch"""
    act=R.choice(['delete','archive','fork','truncate','touch','days','tz','fork','copy','none'])
    ex=[p for p in files if os.path.exists(f'{H}/{p}')]
    if not ex: return []
    p=R.choice(ex); fp=f'{H}/{p}'; log.append((act,p[-20:]))
    if act=='delete': os.remove(fp); del files[p]
    elif act=='archive' and '.codex/sessions' in p:
        q='.codex/archived_sessions/'+os.path.basename(p); os.makedirs(f'{H}/.codex/archived_sessions',exist_ok=True); os.rename(fp,f'{H}/{q}'); files[q]=files.pop(p); pos[q]=pos.pop(p)
    elif act=='rewrite':
        b=files[p].split(b'\n'); b=[x for i,x in enumerate(b) if i==0 or R.random()<.7]; files[p]=b'\n'.join(b)+(b'' if b[-1]==b'' else b'\n'); open(fp+'.t','wb').write(files[p]); os.rename(fp+'.t',fp); pos[p]=len(files[p])
    elif act=='truncate':
        n=R.randint(0,os.path.getsize(fp)); os.truncate(fp,n); pos[p]=n
    elif act=='touch': os.utime(fp)
    elif act=='days': return ['--days',str(R.choice([1,3,7,30,60]))]
    elif act=='copy' and '.claude' in p:
        q=os.path.dirname(p)+'/'+str(uuid.UUID(int=R.getrandbits(128),version=4))+'.jsonl'; files[q]=files[p]; pos[q]=0
    elif act=='fork' and '.codex' in p:
        lines=files[p].decode().rstrip('\n').split('\n'); par=json.loads(lines[0])['payload']['id']; cut=R.randint(1,len(lines)); nid=str(uuid.UUID(int=R.getrandbits(128),version=4))
        last=json.loads(lines[cut-1])['timestamp']; t=dt.datetime.fromisoformat(last.replace('Z','+00:00'))+dt.timedelta(minutes=30)
        meta=json.loads(lines[0]); meta['payload']=dict(meta['payload'],id=nid,forked_from_id=par,timestamp=iso(t)); meta['timestamp']=iso(t)
        body=[json.loads(x) for x in lines[1:cut]]
        for x in body: x['timestamp']=iso(t)
        tot=None
        for x in body:
            if x['type']=='event_msg': tot=x['payload']['info']['total_token_usage']
        tot=dict(tot or dict(input_tokens=0,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=0))
        for k in range(R.randint(0,4)):
            t+=dt.timedelta(minutes=3); body.append({'timestamp':iso(t),'type':'turn_context','payload':{'turn_id':'t%d'%R.randint(0,10**9),'cwd':'/nope0','model':'gpt-5.5'}})
            ln=dict(input_tokens=R.randint(100,30000),output_tokens=R.randint(5,3000)); ln['cached_input_tokens']=R.randint(0,ln['input_tokens']); ln['reasoning_output_tokens']=0; ln['total_tokens']=ln['input_tokens']+ln['output_tokens']
            for z in tot: tot[z]+=ln[z]
            body.append({'timestamp':iso(t),'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':dict(tot),'last_token_usage':ln,'model_context_window':258400},'rate_limits':None}})
        q='.codex/sessions/'+t.strftime('%Y/%m/%d')+'/rollout-%s-%s.jsonl'%(t.strftime('%Y-%m-%dT%H-%M-%S'),nid)
        files[q]=('\n'.join(json.dumps(l,separators=(',',':')) for l in [meta]+body)+'\n').encode(); pos[q]=0
    return []
KEEP=len(sys.argv)>3
def main():
    bad=0
    for seed in range(int(sys.argv[1]),int(sys.argv[1])+int(sys.argv[2])):
        R=random.Random(seed); now=dt.datetime.now(dt.timezone.utc)
        H=f'{S}/homes/fz{os.getpid()}'; shutil.rmtree(H,ignore_errors=True)
        files,tru=mk(R,now); log=[]; pos={p:0 for p in files}
        for step in range(R.randint(1,5)):
            for p,b in files.items():
                if R.random()<.6 and pos[p]<len(b):
                    n=R.randint(1,len(b)-pos[p]); fp=f'{H}/{p}'; os.makedirs(os.path.dirname(fp),exist_ok=True)
                    with open(fp,'ab') as f: f.write(b[pos[p]:pos[p]+n]); 
                    pos[p]+=n
            os.makedirs(H,exist_ok=True); cost(H)
            for _ in range(R.randint(0,2)):
                a=mutate(R,H,files,pos,log); cost2(H,a) if a else None
        for p,b in files.items():
            if pos[p]<len(b):
                fp=f'{H}/{p}'; os.makedirs(os.path.dirname(fp),exist_ok=True)
                with open(fp,'ab') as f: f.write(b[pos[p]:])
        inc=cost(H); again=[cost(H) for _ in range(3)] if KEEP else []
        if KEEP: shutil.copytree(H,S+'/homes/keep%d'%seed,dirs_exist_ok=True)
        shutil.rmtree(H+'/.cache',ignore_errors=True); fresh=cost(H)
        if KEEP: print('again==fresh',[a==fresh for a in again])
        tt={k:sum(d[4] or 0 for d in fresh[k]) for k in ('claude','codex')}
        ok=inc==fresh; tok=True
        if not ok or not tok:
            bad+=1; print('SEED',seed,'inc==fresh',ok,log)
            if not ok:
                for k in inc:
                    if inc[k]!=fresh.get(k): print('  ',k,'\n   inc  ',inc[k],'\n   fresh',fresh.get(k))
        shutil.rmtree(H,ignore_errors=True)
    print('done bad=',bad)
main()
