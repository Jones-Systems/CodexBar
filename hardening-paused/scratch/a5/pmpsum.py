import sys,re,glob,collections,subprocess
d=sys.argv[1]; pat=sys.argv[2] if len(sys.argv)>2 else None
stacks=[]
for f in sorted(glob.glob(d+'/s*')):
    if f.endswith('stdout'): continue
    txt=open(f,errors='replace').read()
    for th in re.split(r'\nThread ',txt)[1:]:
        fr=[]
        for l in th.split('\n'):
            m=re.match(r'#\d+\s+(?:0x[0-9a-f]+ in )?(.*)',l)
            if m: fr.append(re.sub(r' \(.*','',m.group(1)))
        if not fr: continue
        top=fr[0]
        if any(x in top for x in ('futex','epoll','poll','sigtimedwait','__syscall_cancel','semaphore','clone','pthread_cond')): continue
        stacks.append(fr)
names=sorted({x for s in stacks for x in s})
dem=subprocess.run(['docker','exec','-i','a5box','swift','demangle','--simplified','--compact'],input='\n'.join(names),capture_output=True,text=True).stdout.split('\n')
D=dict(zip(names,dem))
print('samples',len(stacks))
inc=collections.Counter(); 
for s in stacks:
    for x in set(s): inc[D.get(x,x)]+=1
for k,v in inc.most_common(60): print(v,k[:200])
