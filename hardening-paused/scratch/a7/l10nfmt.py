# check String(format: L("key"), a, b) arg counts vs en specifiers; and strings with literal % passed to format
import re,sys,os
sys.argv=[sys.argv[0],sys.argv[1]]
src=open('/tmp/claude-0/s/709415252679/scratchpad/n7/l10n.py').read().split("files=sorted")[0]
exec(src)
E,_=parse(root+'/Sources/CodexBar/Resources/en.lproj/Localizable.strings')
def args(s,i):
    # s[i] is just after opening paren; return list of top-level args text and end
    d=0;cur='';out=[];q=False
    while i<len(s):
        c=s[i]
        if q:
            cur+=c
            if c=='\\': cur+=s[i+1]; i+=2; continue
            if c=='"': q=False
        else:
            if c=='"': q=True;cur+=c
            elif c in '([{': d+=1;cur+=c
            elif c in ')]}':
                if d==0: out.append(cur.strip()); return out,i
                d-=1;cur+=c
            elif c==',' and d==0: out.append(cur.strip());cur=''
            else: cur+=c
        i+=1
    return out,i
n=0
for r,_,fs in os.walk(root+'/Sources'):
    for f in fs:
        if not f.endswith('.swift'): continue
        p=os.path.join(r,f);s=open(p,encoding='utf-8').read()
        for m in re.finditer(r'String\(\s*format:\s*',s):
            a,_e=args(s,m.end())
            mm=re.match(r'^L\(\s*"((?:[^"\\]|\\.)*)"\s*\)$',a[0])
            line=s.count('\n',0,m.start())+1
            if not mm: continue
            k=mm.group(1);v=E.get(k,k);n+=1
            rest=[x for x in a[1:] if x and not x.startswith('locale:')]
            sp=specs(v)
            if any(x.startswith('arguments:') for x in rest): continue
            if len(sp)!=len(rest): print('ARGCOUNT',p[len(root)+1:],line,k,sp,rest)
            stray=re.sub(r'%%','',v)
            for q in re.finditer(r'%',stray):
                if not spec.match(stray,q.start()): print('STRAY',p,line,k,v)
            for (pos,t),arg in zip(sp,rest):
                if t.endswith('d') and re.match(r'^"|\.description|String\(|Text',arg): print('TYPE',p[len(root)+1:],line,k,t,arg)
                if t.endswith('@') and re.search(r'\.count$|^Int\(|^\d+$',arg): print('TYPE',p[len(root)+1:],line,k,t,arg)
        for m in re.finditer(r'(?<![\w.])L\(\s*"((?:[^"\\]|\\.)*)"\s*,',s):
            a,_e=args(s,m.start()+2)
            k=m.group(1);line=s.count('\n',0,m.start())+1
            if any(x.startswith('language:') for x in a): continue
            v=E.get(k,k);sp=specs(v);n+=1
            if len(sp)!=len(a)-1: print('ARGCOUNT2',p[len(root)+1:],line,k,sp,a[1:])
print('checked',n)
