import json,os,shutil,subprocess,datetime as dt,sys
S='/tmp/claude-0/s/709415252679/scratchpad/n5'
now=dt.datetime.now(dt.timezone.utc)
def iso(t): return t.astimezone(dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.')+'%03dZ'%(t.microsecond//1000)
def asst(t,mid,rid,model='claude-sonnet-4-6',inp=100,cc=0,cr=0,out=10,h1=None,side=False,extra=None,usage=None,sid='s1',top=None):
    u=dict(input_tokens=inp,cache_creation_input_tokens=cc,cache_read_input_tokens=cr,output_tokens=out)
    if h1 is not None: u['cache_creation']={'ephemeral_5m_input_tokens':cc-h1,'ephemeral_1h_input_tokens':h1}
    if usage: u.update(usage)
    d={'type':'assistant','timestamp':iso(t),'sessionId':sid,'isSidechain':side,'cwd':'/p','message':{'id':mid,'role':'assistant','model':model,'usage':u,'type':'message','content':[]},'uuid':'u'}
    if rid: d['requestId']=rid
    if top: d.update(top)
    return d
def run(name,files,args=(),tz='America/New_York',keep=False,raw=None):
    H=f'{S}/homes/sc_{name}'
    if not keep: shutil.rmtree(H,ignore_errors=True)
    for p,ls in files.items():
        fp=f'{H}/.claude/projects/{p}'; os.makedirs(os.path.dirname(fp),exist_ok=True)
        with open(fp,'w') as f: f.write(''.join((l if isinstance(l,str) else json.dumps(l,separators=(',',':')))+'\n' for l in ls))
    e=dict(os.environ,TZ_OVERRIDE=tz)
    r=subprocess.run([S+'/tools/hb',H,'cost','--provider','claude','--format','json',*args],capture_output=True,text=True,env=e)
    if r.returncode or not r.stdout.strip(): print(name,'rc',r.returncode,r.stderr); return None
    p=json.loads(r.stdout)[0]
    print(f'{name:28}',{k:v for k,v in p['totals'].items() if k not in('provenance',)}); 
    for d in p['daily']: print('     ',d['date'],d.get('totalTokens'),d.get('totalCost'),[(m['modelName'],m.get('cost')) for m in d.get('modelBreakdowns',[])])
    return p
if __name__=='__main__':
    t=now-dt.timedelta(days=2)
    run('resume_copy',{'a/s1.jsonl':[asst(t,'m1','r1')],'a/s2.jsonl':[asst(t,'m1','r1',sid='s2'),asst(t+dt.timedelta(minutes=1),'m2','r2',sid='s2')]})
    run('subagent',{'a/s1.jsonl':[asst(t,'m1','r1')],'a/s1/subagents/agent-x.jsonl':[asst(t,'m9','r9',side=True),asst(t,'m1','r1',side=True)]})
    run('no_request_id',{'a/s1.jsonl':[asst(t,'m1',None,out=5),asst(t,'m1',None,out=10)]})
    run('no_reqid_twofiles',{'a/s1.jsonl':[asst(t,'m1',None,out=10)],'a/s2.jsonl':[asst(t,'m1',None,out=10,sid='s2')]})
    run('h1',{'a/s1.jsonl':[asst(t,'m1','r1',cc=1000000,h1=1000000,inp=0,out=0)]})
    run('h5',{'a/s1.jsonl':[asst(t,'m1','r1',cc=1000000,h1=0,inp=0,out=0)]})
    for m in ['claude-opus-4-8[1m]','claude-opus-4-8-20260101','us.anthropic.claude-opus-4-8-v1:0','anthropic/claude-opus-4.8','claude-opus-4-8@20260101','claude-opus-5-6','claude-opus-9','claude-haiku-4-5','<synthetic>','claude-fable-1','claude-sonnet-4-5','claude-3-5-haiku-20241022','CLAUDE-OPUS-4-8']:
        run('m_'+m.replace('/','_').replace(':','_').strip('<>'),{'a/s1.jsonl':[asst(t,'m1','r1',model=m,inp=1000000,out=0)]})
    run('mix_unknown',{'a/s1.jsonl':[asst(t,'m1','r1'),asst(t,'m2','r2',model='claude-opus-9')]})
