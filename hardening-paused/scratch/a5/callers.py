import sys,re,glob,collections,subprocess
d,pat=sys.argv[1],sys.argv[2]
c=collections.Counter(); 
for f in sorted(glob.glob(d+'/s[0-9]*')):
    for th in re.split(r'\nThread ',open(f,errors='replace').read())[1:]:
        fr=[re.sub(r' \(.*','',m.group(1)) for m in (re.match(r'#\d+\s+(?:0x[0-9a-f]+ in )?(.*)',l) for l in th.split('\n')) if m]
        idx=[i for i,x in enumerate(fr) if pat in x]
        if idx: c[tuple(fr[idx[-1]:idx[-1]+4])]+=1
names=sorted({x for s in c for x in s})
dem=subprocess.run(['docker','exec','-i','a5box','swift','demangle','--simplified','--compact'],input='\n'.join(names),capture_output=True,text=True).stdout.split('\n')
D=dict(zip(names,dem))
for k,v in c.most_common(12): print(v,' <- '.join(D[x][:140] for x in k))
