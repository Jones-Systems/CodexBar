import json,os,shutil,subprocess,datetime as dt,sys
S='/tmp/claude-0/s/709415252679/scratchpad/n5'; H=S+'/homes/mp'; now=dt.datetime.now(dt.timezone.utc)
MODE=sys.argv[1] if len(sys.argv)>1 else 'delete'
iso=lambda t:t.strftime('%Y-%m-%dT%H:%M:%S.000Z')
def ev(t,n,tot): return {'timestamp':iso(t),'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':dict(input_tokens=tot,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=tot),'last_token_usage':dict(input_tokens=n,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=n)}}}
def meta(t,i,f=None):
    p={'id':i,'timestamp':iso(t),'cwd':'/nope','originator':'codex_cli_rs','cli_version':'0.99.0','source':'cli'}
    if f: p['forked_from_id']=f
    return {'timestamp':iso(t),'type':'session_meta','payload':p}
tc=lambda t:{'timestamp':iso(t),'type':'turn_context','payload':{'turn_id':'t%d'%t.timestamp(),'cwd':'/nope','model':'gpt-5.5'}}
def path(t,i): return f"{H}/.codex/sessions/{t:%Y/%m/%d}/rollout-{t:%Y-%m-%dT%H-%M-%S}-{i}.jsonl"
def app(p,ls):
    os.makedirs(os.path.dirname(p),exist_ok=True); open(p,'a').write(''.join(json.dumps(l,separators=(',',':'))+'\n' for l in ls))
def show(tag,*a,refresh=True):
    r=subprocess.run([S+'/tools/hb',H,'cost','--provider','codex','--format','json',*(['--refresh'] if refresh else []),*a],capture_output=True,text=True); p=json.loads(r.stdout)[0]
    print(f'{tag:38}','total',p['totals'].get('totalTokens'),'established',p['historyCoverageIsEstablished'],'unmetered',p['coverage']['unmetered'],'updatedAt',p['updatedAt'][11:],[(d['date'][5:],d.get('totalTokens')) for d in p['daily']])
shutil.rmtree(H,ignore_errors=True)
P,C,D=('00000000-0000-4000-8000-00000000000%d'%i for i in (1,2,3))
h=dt.timedelta(hours=1); d=dt.timedelta(days=1)
tp=now-5*d
td=now-3*d; app(path(td,D),[meta(td,D),tc(td),ev(td,20000,20000)])
show("before fork")
tcx=now-dt.timedelta(minutes=70); m=meta(tcx,C,P); m['payload']['source']={"subagent":{"thread_spawn":{"parent_thread_id":P,"depth":1,"agent_nickname":"x","agent_role":"worker"}}}; app(path(tcx,C),[m,meta(tcx,P),tc(tcx),ev(tcx,1000,1000),tc(tcx+h),ev(tcx+h,50,1050)])
show("fork of never-saved parent")
show('again'); show('again')
for i in range(1,5):
    t=now-dt.timedelta(minutes=50-i*10); app(path(td,D),[tc(t),ev(t,5000,20000+5000*i)]); show(f'other session +5000 (expect {21050+5000*i if MODE!="delete" else 20000+5000*i}+)')
import time; show('no --refresh',refresh=False)
raise SystemExit
if len(sys.argv)>2: raise SystemExit
shutil.rmtree(H+'/.cache'); show('fresh cache'); show('again')
t=now-dt.timedelta(minutes=2); app(path(td,D),[tc(t),ev(t,5000,45000)]); show('fresh, other session +5000'); show('again')
