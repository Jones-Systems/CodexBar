#!/usr/bin/env python3
"""Synthetic Claude/Codex homes. gen.py HOME --claude-files N --codex-files N --turns N --pad BYTES --days D --seed S --now ISO"""
import argparse, json, os, random, uuid, datetime as dt
ap = argparse.ArgumentParser()
ap.add_argument('home'); ap.add_argument('--claude-files', type=int, default=5)
ap.add_argument('--codex-files', type=int, default=5); ap.add_argument('--turns', type=int, default=8)
ap.add_argument('--pad', type=int, default=500); ap.add_argument('--days', type=int, default=30)
ap.add_argument('--seed', type=int, default=1); ap.add_argument('--now', default=None)
a = ap.parse_args()
R = random.Random(a.seed)
now = dt.datetime.fromisoformat(a.now) if a.now else dt.datetime.now(dt.timezone.utc)
def uid(): return str(uuid.UUID(int=R.getrandbits(128), version=4))
def iso(t): return t.astimezone(dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.') + '%03dZ' % (t.microsecond//1000)
def pad(): return ''.join(R.choice('abcdefghij klmnop\\n"xyz') for _ in range(min(200,a.pad))) * max(1, a.pad//200)
CP = {'claude-opus-4-8':(5,25,6.25,.5),'claude-sonnet-4-6':(3,15,3.75,.3),'claude-haiku-4-5-20251001':(1,5,1.25,.1)}
XP = {'gpt-5.5':(5,30,.5),'gpt-5.4-mini':(.75,4.5,.075),'gpt-5.3-codex':(1.75,14,.175)}
truth = {'claude':{'tokens':0,'cost':0.0},'codex':{'tokens':0,'cost':0.0}}
nb = 0
def write(p, lines):
    global nb
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p,'w') as f:
        for l in lines:
            s = json.dumps(l, separators=(',',':')); f.write(s+'\n'); nb += len(s)+1
def stamp(p, t): os.utime(p, (t.timestamp(), t.timestamp()))
cl = os.path.join(a.home,'.claude','projects')
for i in range(a.claude_files):
    sid = uid(); proj = '-home-u-proj%d' % (i % 12)
    t = now - dt.timedelta(days=R.random()*(a.days-2)+0.2)
    lines = []
    for k in range(a.turns):
        t += dt.timedelta(seconds=R.randint(5,90))
        lines.append({'parentUuid':None,'isSidechain':False,'userType':'external','cwd':'/home/u/proj','sessionId':sid,'version':'2.1.150','type':'user','message':{'role':'user','content':[{'type':'tool_result','tool_use_id':'toolu_%d'%k,'content':pad()}]},'uuid':uid(),'timestamp':iso(t)})
        m = R.choice(list(CP)); mid='msg_'+uid()[:22]; rid='req_'+uid()[:22]
        u = dict(input_tokens=R.randint(1,50),cache_creation_input_tokens=R.randint(0,9000),cache_read_input_tokens=R.randint(0,150000),output_tokens=R.randint(1,3000),service_tier='standard')
        n = R.randint(1,3)
        for j in range(n):
            t += dt.timedelta(milliseconds=R.randint(50,900))
            uu = dict(u); 
            if j < n-1: uu['output_tokens'] = max(1, u['output_tokens']*(j+1)//(n+1))
            uu['cache_creation'] = {'ephemeral_5m_input_tokens':uu['cache_creation_input_tokens'],'ephemeral_1h_input_tokens':0}
            lines.append({'parentUuid':uid(),'isSidechain':False,'userType':'external','cwd':'/home/u/proj','sessionId':sid,'version':'2.1.150','message':{'model':m,'id':mid,'type':'message','role':'assistant','content':[{'type':'text','text':pad()[:300]}],'stop_reason':None,'usage':uu},'requestId':rid,'type':'assistant','uuid':uid(),'timestamp':iso(t)})
        p = CP[m]
        truth['claude']['tokens'] += u['input_tokens']+u['cache_creation_input_tokens']+u['cache_read_input_tokens']+u['output_tokens']
        truth['claude']['cost'] += (u['input_tokens']*p[0]+u['output_tokens']*p[1]+u['cache_creation_input_tokens']*p[2]+u['cache_read_input_tokens']*p[3])/1e6
    fp = os.path.join(cl, proj, sid+'.jsonl'); write(fp, lines); stamp(fp, t)
cx = os.path.join(a.home,'.codex','sessions')
for i in range(a.codex_files):
    sid = uid(); t = now - dt.timedelta(days=R.random()*(a.days-2)+0.2)
    start = t
    lines = [{'timestamp':iso(t),'type':'session_meta','payload':{'id':sid,'timestamp':iso(t),'cwd':'/home/u/proj%d'%(i%9),'originator':'codex_cli_rs','cli_version':'0.99.0','source':'cli','model_provider':'openai'}}]
    tot = dict(input_tokens=0,cached_input_tokens=0,output_tokens=0,reasoning_output_tokens=0,total_tokens=0)
    m = R.choice(list(XP))
    for k in range(a.turns):
        t += dt.timedelta(seconds=R.randint(5,90)); tid = uid()
        lines.append({'timestamp':iso(t),'type':'turn_context','payload':{'turn_id':tid,'cwd':'/home/u/proj%d'%(i%9),'approval_policy':'never','model':m,'effort':'high','summary':'auto'}})
        lines.append({'timestamp':iso(t),'type':'response_item','payload':{'type':'message','role':'user','content':[{'type':'input_text','text':pad()}]}})
        lines.append({'timestamp':iso(t),'type':'response_item','payload':{'type':'function_call_output','call_id':'c%d'%k,'output':pad()}})
        ln = dict(input_tokens=R.randint(1000,150000),output_tokens=R.randint(5,3000))
        ln['cached_input_tokens']=R.randint(0,ln['input_tokens']); ln['reasoning_output_tokens']=R.randint(0,ln['output_tokens'])
        ln['total_tokens']=ln['input_tokens']+ln['output_tokens']
        for q in tot: tot[q]+=ln[q]
        t += dt.timedelta(seconds=R.randint(1,30))
        ev = {'timestamp':iso(t),'type':'event_msg','payload':{'type':'token_count','info':{'total_token_usage':dict(tot),'last_token_usage':ln,'model_context_window':258400},'rate_limits':{'primary':{'used_percent':12.0,'window_minutes':300,'resets_at':int(t.timestamp())+9000},'secondary':None}}}
        lines.append(ev)
        if R.random()<0.3: lines.append(ev)
        p = XP[m]
        truth['codex']['tokens'] += ln['total_tokens']
        truth['codex']['cost'] += ((ln['input_tokens']-ln['cached_input_tokens'])*p[0]+ln['cached_input_tokens']*p[2]+ln['output_tokens']*p[1])/1e6
    fp = os.path.join(cx, start.strftime('%Y/%m/%d'), 'rollout-%s-%s.jsonl'%(start.strftime('%Y-%m-%dT%H-%M-%S'), sid)); write(fp, lines); stamp(fp, t)
truth['bytes']=nb
print(json.dumps(truth))
