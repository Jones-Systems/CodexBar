import sys
S='/tmp/claude-0/s/709415252679/scratchpad/n5'
s=open(S+'/tools/missing_parent.py').read(); head=s[:s.index('tp=now-5*d')]
exec(head.replace("sys.argv[1] if len(sys.argv)>1 else 'delete'","'x'"))
def case(name,make,after=None):
    shutil.rmtree(H,ignore_errors=True)
    td=now-3*d; app(path(td,D),[meta(td,D),tc(td),ev(td,20000,20000)]); r0=res()
    tb=now-dt.timedelta(minutes=90); p=path(tb,C); os.makedirs(os.path.dirname(p),exist_ok=True); make(p,tb); r1=res(); r2=res()
    t=now-dt.timedelta(minutes=20); app(path(td,D),[tc(t),ev(t,5000,25000)]); r3=res(); r4=res()
    print(f'{name:28}',r0,r1,r2,'| +5000 ->',r3,r4)
def res():
    r=subprocess.run([S+'/tools/hb',H,'cost','--provider','codex','--format','json','--refresh'],capture_output=True,text=True); p=json.loads(r.stdout)[0]
    return (p['totals'].get('totalTokens'),'ok' if p['historyCoverageIsEstablished'] else 'PENDING')
W=lambda p,b: open(p,'wb').write(b)
full=lambda t:(''.join(json.dumps(l,separators=(',',':'))+'\n' for l in [meta(t,C),tc(t),ev(t,100,100)])).encode()
case('normal',lambda p,t:W(p,full(t)))
case('empty',lambda p,t:W(p,b''))
case('garbage',lambda p,t:W(p,os.urandom(5000)))
case('nul bytes',lambda p,t:W(p,full(t)+b'\0'*5000+b'\n'))
case('partial last line',lambda p,t:W(p,full(t)+b'{"timestamp":"2026'))
case('only partial line',lambda p,t:W(p,b'{"timestamp":"2026-12'))
case('directory',lambda p,t:os.makedirs(p))
case('dangling symlink',lambda p,t:os.symlink('/nonexistent/x',p))
case('fifo',lambda p,t:None)
def big(p,t):
    b=full(t).split(b'\n'); W(p,b'\n'.join(b[:2])+b'\n'+b'{"timestamp":"%s","type":"response_item","payload":{"x":"'%iso(t).encode()+b'a'*30_000_000+b'"}}\n'+b[2]+b'\n')
case('30MB line',big)
case('no session_meta',lambda p,t:W(p,b'\n'.join(full(t).split(b'\n')[1:])))
case('crlf',lambda p,t:W(p,full(t).replace(b'\n',b'\r\n')))
case('self fork',lambda p,t:W(p,full(t).replace(b'"source":"cli"',b'"source":"cli","forked_from_id":"%s"'%C.encode())))
case('zero-token fork',lambda p,t:W(p,(json.dumps(meta(t,C,P),separators=(',',':'))+'\n').encode()))
