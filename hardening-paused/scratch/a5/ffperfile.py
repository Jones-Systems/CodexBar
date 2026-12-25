import sys,sqlite3,glob,json,os
sys.argv_=sys.argv; seed=sys.argv[1]; S='/tmp/claude-0/s/709415252679/scratchpad/n5'; H=f'{S}/homes/kf{seed}'
import subprocess,shutil
F=H+'f'; shutil.rmtree(F,ignore_errors=True); shutil.copytree(H,F); shutil.rmtree(F+'/.cache'); subprocess.run([S+'/tools/hb',F,'cost','--provider','codex','--days','20','--format','json','--refresh'],capture_output=True)
def load(h):
    c=sqlite3.connect(h+'/.cache/CodexBar/cost-usage/cost-usage.sqlite')
    return {os.path.basename(p):(t,k,comp) for p,t,k,comp in c.execute('select f.path,(select sum(input_tokens+output_tokens) from file_day_aggregates a where a.file_id=f.id),l.dependency_key,f.scan_complete from files f left join fork_lineage l on l.file_id=f.id')}
a,b=load(H),load(F)
fs=sorted(glob.glob(H+'/.codex/**/*.jsonl',recursive=True),key=os.path.basename)
info={}
for p in fs:
    L=[json.loads(x) for x in open(p)]; m=L[0]['payload']; 
    tc=[l['payload']['info']['total_token_usage']['total_tokens'] for l in L if l['type']=='event_msg']
    info[m['id']]=(tc,m.get('forked_from_id'))
    par=info.get(m.get('forked_from_id'))
    own=(tc[-1] if tc else 0)
    nm=sum(1 for l in L if l['type']=='session_meta')
    # own = total minus copied prefix
    k=os.path.basename(p)
    copied=[l for l in L[1:] if l['timestamp']==L[0]['timestamp']]
    ct=[l['payload']['info']['total_token_usage']['total_tokens'] for l in copied if l['type']=='event_msg']
    own-= (ct[-1] if ct and m.get('forked_from_id') else 0)
    print(k[-13:-6],'t0',L[0]['timestamp'][5:19],'from',(m.get('forked_from_id') or '-')[-7:],'metas',nm,'events',len(tc),'copied',len(ct),'own_truth',own,'| inc',a.get(k,(0,))[0],'fresh',b.get(k,(0,))[0], (b.get(k) or (0,''))[1] and b[k][1][:40])
