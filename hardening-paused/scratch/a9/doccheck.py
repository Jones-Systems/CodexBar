import re,subprocess,sys,os,collections
root=sys.argv[1]; files=sys.argv[2:]
tracked=set(subprocess.run(['git','-C',root,'ls-files'],capture_output=True,text=True).stdout.split('\n'))
dirs=set()
for t in tracked:
    p=os.path.dirname(t)
    while p: dirs.add(p); p=os.path.dirname(p)
base=collections.defaultdict(list)
for t in tracked: base[os.path.basename(t)].append(t)
mk=set(re.findall(r'^([a-z-]+(?: [a-z-]+)*):',open(root+'/Makefile').read(),re.M)); mk={x for m in mk for x in m.split()}
alltext={}
def grep(sym):
    r=subprocess.run(['git','-C',root,'grep','-lF','--',sym,'--','Sources','Scripts','Tests','TestsLinux','Package.swift','.github','Makefile','bin','WidgetExtension'],capture_output=True,text=True).stdout
    return bool(r)
cache={}
for f in files:
    txt=open(os.path.join(root,f),errors='replace').read().split('\n')
    for n,l in enumerate(txt,1):
        for tok in re.findall(r'(?<![\w/.~$-])((?:Scripts|Sources|Tests|TestsLinux|TestsPlugin|docs|WidgetExtension|\.github|\.agents|bin|Fixtures)/[\w./+*{}<>-]+)',l):
            t=tok.rstrip('.,/')
            if any(c in t for c in '*{<>'): continue
            if t not in tracked and t not in dirs: print(f'{f}:{n}: path {t}')
        for m in re.findall(r'\bmake ([a-z][a-z-]+)',l):
            if '`' in l or l.startswith('make') or 'make ' in l[:8]:
                if m not in mk and re.search(r'`[^`]*make '+m,l): print(f'{f}:{n}: make target {m}')
        for tok in re.findall(r'`([A-Z][A-Za-z0-9]+(?:\+[A-Za-z0-9]+)?\.(?:swift|py|sh|mjs|json))`',l):
            if tok not in base: print(f'{f}:{n}: file {tok}')
        for tok in re.findall(r'\b((?:CODEXBAR|JONES)_[A-Z0-9_]+)\b',l):
            if tok not in cache: cache[tok]=grep(tok)
            if not cache[tok]: print(f'{f}:{n}: env {tok}')
        for tok in re.findall(r'`([A-Z][A-Za-z0-9]{5,})(?:\.[a-zA-Z(][\w()]*)?`',l):
            if tok not in cache: cache[tok]=grep(tok)
            if not cache[tok]: print(f'{f}:{n}: symbol {tok}')
