import re,sys,os,glob
def slug(h):
    h=re.sub(r'`','',h.strip()); h=re.sub(r'\[([^\]]*)\]\([^)]*\)',r'\1',h)
    h=h.lower(); h=re.sub(r'[^\w\- ]','',h); return h.replace(' ','-')
def anchors(p):
    out={};s=set();fence=False
    for l in open(p,encoding='utf8'):
        if l.startswith('```'): fence=not fence
        m=re.match(r'#{1,6}\s+(.*)',l)
        if m and not fence:
            a=slug(m.group(1)); n=out.get(a,0); out[a]=n+1; s.add(a if n==0 else f'{a}-{n}')
    return s
for f in sys.argv[1:]:
    t=open(f,encoding='utf8').read()
    for m in re.finditer(r'\]\(([^)\s]+)\)',t):
        u=m.group(1)
        if re.match(r'[a-z]+:',u): continue
        path,_,frag=u.partition('#')
        tgt=os.path.normpath(os.path.join(os.path.dirname(f),path)) if path else f
        if not os.path.exists(tgt): print(f,'MISSING',u); continue
        if frag and tgt.endswith('.md') and frag not in anchors(tgt): print(f,'NOANCHOR',u)
