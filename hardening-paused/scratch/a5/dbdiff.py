import sqlite3,sys,os,shutil,subprocess,json
S='/tmp/claude-0/s/709415252679/scratchpad/n5'
seed=sys.argv[1]; H=f'{S}/homes/keep{seed}'; F=f'{S}/homes/keep{seed}f'
def q(db):
    c=sqlite3.connect(db); out={}
    cols=[r[1] for r in c.execute('pragma table_info(files)')]
    for r in c.execute('select * from files'):
        d=dict(zip(cols,r)); fid=d['id']
        agg=c.execute('select day,model,input_tokens,cached_tokens,output_tokens from file_day_aggregates where file_id=? order by 1,2',(fid,)).fetchall()
        lin=c.execute('select * from fork_lineage where file_id=?',(fid,)).fetchall()
        rows=c.execute("select count(*) from token_snapshots where file_id=?",(fid,)).fetchone()
        out[os.path.basename(d['path'])[-17:-6]]={'agg':agg,'lin':lin,'nsnap':rows,'complete':d.get('scan_complete'),'size':d.get('size'),'parsed':d.get('parsed_bytes')}
    md=c.execute('select payload from scan_metadata').fetchall()
    return out,[json.loads(m[0]) for m in md]
shutil.rmtree(F,ignore_errors=True); shutil.copytree(H,F); shutil.rmtree(F+'/.cache')
subprocess.run([S+'/tools/hb',F,'cost','--provider','both','--days','20','--format','json','--refresh'],capture_output=True)
a,ma=q(H+'/.cache/CodexBar/cost-usage/cost-usage.sqlite'); b,mb=q(F+'/.cache/CodexBar/cost-usage/cost-usage.sqlite')
for k in sorted(set(a)|set(b)):
    x,y=a.get(k),b.get(k); same= x and y and x['agg']==y['agg'] and x['complete']==y['complete']
    print(k,'SAME' if same else 'DIFF', {kk:vv for kk,vv in (x or {}).items() if kk!='agg'})
    if not same: print('   inc  ',x); print('   fresh',y)
for m in (ma,mb): print({k:(v if len(str(v))<200 else '...') for k,v in m[0].items()})
