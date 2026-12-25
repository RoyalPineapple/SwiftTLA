import re
TOK=re.compile(r'\s*(<<|>>|\|->|:>|@@|\[|\]|\{|\}|\(|\)|,|"[^"]*"|-?\d+|TRUE|FALSE|[A-Za-z_][A-Za-z0-9_]*)')
def tokens(s):
    pos=0; out=[]
    s=s.strip()
    while pos<len(s):
        m=TOK.match(s,pos)
        if not m: raise ValueError(s[pos:pos+40])
        out.append(m.group(1)); pos=m.end()
    return out
class P:
    def __init__(s,t): s.t=t; s.i=0
    def peek(s): return s.t[s.i] if s.i<len(s.t) else None
    def take(s,x=None):
        v=s.t[s.i]; s.i+=1
        if x and v!=x: raise ValueError((x,v,s.t[s.i-5:s.i+5]))
        return v
    def expr(s):
        v=s.atom()
        while s.peek() in (':>','@@'):
            op=s.take()
            if op==':>':
                w=s.atom(); v=('fn',((v,w),))
            else:
                w=s.atom_or_fn(); v=('fn',tuple(sorted(set(v[1])|set(w[1]),key=repr)))
        return v
    def atom_or_fn(s):
        return s.expr()
    def atom(s):
        t=s.take()
        if t=='(':
            v=s.expr(); s.take(')'); return v
        if t=='<<':
            items=[]
            while s.peek()!='>>':
                items.append(s.expr())
                if s.peek()==',': s.take()
            s.take('>>'); return ('seq',tuple(items))
        if t=='{':
            items=[]
            while s.peek()!='}':
                items.append(s.expr())
                if s.peek()==',': s.take()
            s.take('}'); return ('set',tuple(sorted(items,key=repr)))
        if t=='[':
            items=[]
            while s.peek()!=']':
                k=s.take(); s.take('|->'); items.append((k,s.expr()))
                if s.peek()==',': s.take()
            s.take(']'); return ('rec',tuple(sorted(items)))
        if t.startswith('"'): return t[1:-1]
        if t in('TRUE','FALSE'): return t=='TRUE'
        if re.match(r'-?\d+$',t): return int(t)
        return t
def parse(s): return P(tokens(s)).expr()
def states(path):
    txt=open(path).read()
    for block in txt.split('\nState ')[0:]:
        if '/\\' not in block: continue
        st={}
        for part in re.split(r'\n/\\ ',block)[1:]:
            k,v=part.split(' = ',1)
            st[k.strip()]=parse(v.strip())
        yield st
