import re,sys,collections
sys.path.insert(0,'/tmp/probe'); import tla
NUM={'one':1,'two':2,'three':3}
def nums(s): return tuple(NUM[x] for x in re.findall(r'\b(one|two|three)\b',s))
def swift_key(fields):
    f=dict(x.split('=',1) for x in fields.split('|'))
    k={}
    k['atCounter']=tuple(re.findall(r'Customer\d',f['self.atCounter']))
    k['atWindow']=nums(f['self.atWindow'])
    k['holders']=tuple(re.findall(r'Holder\(number: (\w+), id: (Customer\d)\)',f['self.holders']))
    k['holders']=tuple((NUM[a],b) for a,b in k['holders'])
    k['line']=tuple(re.findall(r'Place\(id: (Customer\d), wants: (\w+)\)',f['self.line']))
    g=f['deli.kitchen.self.grill']
    m=re.search(r'number: (\w+), item: (\w+)',g)
    k['grill']=('empty',) if g=='empty' else ('cooking',NUM[m.group(1)],m.group(2))
    k['reuben']=int(re.search(r'reuben: (\d+)',f['deli.kitchen.self.onHand']).group(1))
    k['rail']=tuple((NUM[a],b) for a,b in re.findall(r'Slip\(number: (\w+), item: (\w+)\)',f['deli.kitchen.self.rail']))
    k['vanCalled']=f['deli.kitchen.self.vanCalled']=='true'
    k['van.called']=f['deli.kitchen.van.called']=='true'
    k['stops']=int(f['deli.kitchen.van.stopsMade'])
    cnt=lambda s: 0 if s=='[]' else s.count('(')+ (1 if re.match(r'^\[\w+\]$',s) else 0) if '(' in s or re.match(r'^\[\w+\]$',s) else len(s.strip('[]').split(', '))
    k['vanout']=f['deli.kitchen.van.outputs waiting']!='[]'
    k['vanin']=f['deli.kitchen.van.inputs waiting']!='[]'
    k['rack']=nums(f['deli.counter.self.rack'])
    k['window']=tuple(sorted((NUM[a],b,c) for a,b,c in re.findall(r'Bag\(number: (\w+), ordered: (\w+), contents: (\w+)\)',f['deli.counter.self.toGoWindow'])))
    k['kout']=f['deli.kitchen.outputs waiting'].count('(number')
    k['kin']=f['deli.kitchen.inputs waiting'].count('(number')
    cs=[]
    for c in ('Customer1','Customer2'):
        p=f'customers[{c}].'
        if p+'visit' in f and f[p+'visit']!='gone':
            cs.append((c,f[p+'visit'],nums(f[p+'inHand']),int(f[p+'daydream']),int(f[p+'attention']),f[p+'ate'],f[p+'wants']))
    k['customers']=tuple(cs)
    return tuple(sorted(k.items()))
def tlc_key(st):
    R=lambda r: dict(r[1])
    d=R(st['deli']); kit=R(d['kitchen']); van=R(kit['van']); ctr=R(d['counter'])
    k={}
    k['atCounter']=tuple(st['atCounter'][1])
    k['atWindow']=tuple(st['atWindow'][1])
    k['holders']=tuple((R(h)['number'],R(h)['id']) for h in st['holders'][1])
    k['line']=tuple((R(p)['id'],R(p)['wants']) for p in st['line'][1])
    g=R(kit['grill'])
    k['grill']=('empty',) if g['tag']=='empty' else ('cooking',R(g['slip'])['number'],R(g['slip'])['item'])
    k['reuben']=R(kit['onHand'])['reuben']
    k['rail']=tuple((R(s)['number'],R(s)['item']) for s in kit['rail'][1])
    k['vanCalled']=kit['vanCalled']; k['van.called']=van['called']; k['stops']=van['stopsMade']
    k['vanout']=len(kit['van_outbox'][1])>0; k['vanin']=len(kit['van_inbox'][1])>0
    k['rack']=tuple(ctr['rack'][1])
    k['window']=tuple(sorted((R(b)['number'],R(b)['ordered'],R(b)['contents']) for b in ctr['toGoWindow'][1]))
    k['kout']=len(d['kitchen_outbox'][1]); k['kin']=len(d['kitchen_inbox'][1])
    cs=[]
    cust=st['customers']
    items=dict(cust[1]) if cust[0]=='fn' else {}
    fmt=lambda s: '['+', '.join(s[1])+']'
    for c in ('Customer1','Customer2'):
        if c in items:
            r=R(items[c])
            cs.append((c,r['visit'],tuple(r['inHand'][1]),r['daydream'],r['attention'],fmt(r['ate']),fmt(r['wants'])))
    k['customers']=tuple(cs)
    pos=(kit['position'],van['position_route'],van['position_drive'])+tuple((c,R(items[c])['position_visitTheDeli'],R(items[c])['position_mind']) for c in sorted(items))
    return tuple(sorted(k.items())),pos
tl=collections.defaultdict(set)
for st in tla.states('/tmp/gate6/tlcdump.dump'):
    a,p=tlc_key(st); tl[a].add(p)
sw=collections.Counter(); first={}
rows={}
for line in open('/tmp/swift-states.tsv'):
    i,lv,par,via,fields=line.rstrip('\n').split('\t')
    key=swift_key(fields); sw[key]+=1
    rows[int(i)]=(int(lv),int(par),via,key)
print('TLC distinct full',sum(len(v) for v in tl.values()),'abstract',len(tl))
print('Swift full',sum(sw.values()),'abstract',len(sw))
only_s=[k for k in sw if k not in tl]; only_t=[k for k in tl if k not in sw]
print('abstract only in swift',len(only_s),'only in tlc',len(only_t))
more=[(k,sw[k],len(tl[k])) for k in sw if k in tl and sw[k]!=len(tl[k])]
print('same abstract, different multiplicity',len(more), sum(a-b for _,a,b in more))
# earliest swift-only
cand=sorted((r[0],i) for i,r in rows.items() if r[3] not in tl)
if cand:
    lv,i=cand[0]; r=rows[i]; pr=rows[r[1]]
    print('FIRST swift-only state',i,'level',lv,'via',r[2]); print(dict(r[3])); print('parent',r[1],'in tlc:',pr[3] in tl); print(dict(pr[3]))
