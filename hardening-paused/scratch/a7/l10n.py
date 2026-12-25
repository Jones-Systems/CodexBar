import re,sys,glob,os,collections
root=sys.argv[1]
def parse(p):
    s=open(p,encoding='utf-8').read()
    # strip comments outside strings
    out={};dups=[]
    i=0;n=len(s);toks=[]
    while i<n:
        c=s[i]
        if s.startswith('/*',i):
            j=s.find('*/',i+2); i=j+2; continue
        if s.startswith('//',i):
            j=s.find('\n',i); i=n if j<0 else j; continue
        if c=='"':
            j=i+1;b=[]
            while s[j]!='"':
                if s[j]=='\\': b.append(s[j:j+2]); j+=2
                else: b.append(s[j]); j+=1
            toks.append(('s',''.join(b)));i=j+1;continue
        if c in '=;': toks.append((c,c))
        elif not c.isspace(): toks.append(('x',c))
        i+=1
    k=0
    while k<len(toks):
        if [t[0] for t in toks[k:k+4]]==['s','=','s',';']:
            key=toks[k][1];v=toks[k+2][1]
            if key in out: dups.append(key)
            out[key]=v;k+=4
        else:
            print('SYNTAX',p,toks[max(0,k-2):k+5]);k+=1
    return out,dups
spec=re.compile(r'%(?:(\d+)\$)?[-+ 0#\']*(\d+|\*)?(?:\.(\d+|\*))?(hh|h|ll|l|q|L|z|t|j)?([@dDuUxXoOfeEgGcCsSpaAF%])')
def specs(v):
    r=[];n=0
    for m in spec.finditer(v):
        if m.group(5)=='%': continue
        n+=1
        pos=int(m.group(1)) if m.group(1) else n
        r.append((pos,(m.group(4) or '')+m.group(5)))
    return sorted(set(r))
files=sorted(glob.glob(root+'/Sources/CodexBar/Resources/*.lproj/*.strings'))
D={}
for f in files:
    d,du=parse(f);D[f]=d
    if du: print('DUP',f,du[:10],len(du))
en=[f for f in files if '/en.lproj/' in f][0];E=D[en]
print('en',len(E))
for f in files:
    d=D[f];miss=set(E)-set(d);extra=set(d)-set(E)
    bad=[(k,E[k],d[k]) for k in d if k in E and specs(E[k])!=specs(d[k])]
    # stray % that would be interpreted as a spec
    print(os.path.basename(os.path.dirname(f)),len(d),'missing',len(miss),'extra',len(extra),'specmismatch',len(bad))
    for b in bad[:10]: print('   ',b)
    if miss: print('   miss',sorted(miss)[:8])
    if extra: print('   extra',sorted(extra)[:8])
# keys used in code
used=collections.defaultdict(list)
pat=re.compile(r'\b(?:L|codexBarLocalized|AppStrings\.tr|localized)\(\s*"((?:[^"\\]|\\.)*)"')
for r,_,fs in os.walk(root+'/Sources'):
    for f in fs:
        if f.endswith('.swift'):
            p=os.path.join(r,f);s=open(p,encoding='utf-8').read()
            for m in pat.finditer(s):
                used[m.group(1)].append((p[len(root)+1:],s.count('\n',0,m.start())+1))
print('used keys',len(used))
mi=[k for k in used if k not in E and '\\(' not in k]
print('used missing from en',len(mi))
for k in sorted(mi): print('  ',repr(k),used[k][:2])
interp=[k for k in used if '\\(' in k]
print('interpolated keys',len(interp))
for k in interp: print('  ',repr(k),used[k][:2])
