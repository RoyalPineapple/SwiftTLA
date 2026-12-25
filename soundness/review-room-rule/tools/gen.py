#!/usr/bin/env python3
"""Writes RoomDef_<P>.tla (the stuck-set rule over the export <P>.tla) and RoomG_<P>.tla (the same spec with an
`info` variable for the graph dump) into <outdir>/<P>/.

usage: gen.py <outdir> <semantics: main|shapes> probes...

Each probe lists its mailboxes (label, queue expression, presence expression, the step that takes its front) and the
room each mailbox's front step needs in each mailbox (Need). Need may read state: on main the export checks room after
the step, on what it actually sent; on shapes a plain link reserves its most before the step, and a copy is checked on
the copy actually named."""
import sys, os

def plain(member, handler, pre='', rec=None):
    q = (f'{pre}.{member}' if pre else member)
    d = (f'{pre}_' if pre else '')
    return [(f'{member}_in', f'{q}_inbox', 'TRUE', f'{d}{member}_receive'),
            (f'{member}_out', f'{q}_outbox', 'TRUE', f'{d}{handler}')]

def copies(fam, ids, handler, pre=''):
    q = (f'{pre}.{fam}' if pre else fam)
    d = (f'{pre}_' if pre else '')
    out = []
    for i in ids:
        out.append((f'{fam}_in_{i}', f'(IF {i} \\in DOMAIN {q}_inbox THEN {q}_inbox[{i}] ELSE <<>>)',
                    f'{i} \\in DOMAIN {q}', f'{d}{fam}_receive({i})'))
        out.append((f'{fam}_out_{i}', f'(IF {i} \\in DOMAIN {q}_outbox THEN {q}_outbox[{i}] ELSE <<>>)',
                    f'{i} \\in DOMAIN {q}', f'{d}{handler}({i})'))
    return out

I2 = ['M_NNN1', 'M_NNN2', 'M_NNN3', 'M_Busy1', 'M_Once1']
I1 = ['M_NNN1']

def probes(sem):
    P = {}
    # L_PingT / L_Ping / L_Cond / L_BusyOnce / L_BusyForever / L_Await: one member m, handler memberSaid.
    P['L_Await'] = (plain('m', 'memberSaid'), {('m_in', 'm_out'): '1',
                    ('m_out', 'm_in'): '1' if sem == 'shapes' else '(IF Len(m_outbox) > 0 /\\ DOMAIN Head(m_outbox) = {"done"} THEN 1 ELSE 0)'})
    P['L_PingOnce'] = (plain('m', 'memberSaid'), {('m_in', 'm_out'): '1', ('m_out', 'm_in'): '1' if sem == 'shapes' else '(IF answered THEN 0 ELSE 1)'})
    for name in ['L_PingT', 'L_Ping', 'L_BusyOnce']:
        P[name] = (plain('m', 'memberSaid'), {('m_in', 'm_out'): '1', ('m_out', 'm_in'): '1'})
    P['L_Cond'] = (plain('m', 'memberSaid'), {('m_in', 'm_out'): '1',
                   ('m_out', 'm_in'): '1' if sem == 'shapes' else '(IF on THEN 1 ELSE 0)'})
    P['L_BusyForever'] = (plain('m', 'memberSaid'), {('m_in', 'm_out'): '1'})
    P['L_BusyForeverB'] = P['L_BusyForever']
    P['C_BusyForever'] = (copies('ms', ['M_Busy1'], 'memberSaid'), {('ms_in_M_Busy1', 'ms_out_M_Busy1'): '1'})
    P['C_BusyOnce'] = (copies('ms', ['M_Once1'], 'memberSaid'), {('ms_in_M_Once1', 'ms_out_M_Once1'): '1', ('ms_out_M_Once1', 'ms_in_M_Once1'): '1'})
    P['O_PingT'] = (plain('m', 'memberSaid', pre='p'), {('m_in', 'm_out'): '1', ('m_out', 'm_in'): '1'})
    P['L_Drain'] = (plain('a', 'aSaid') + plain('b', 'bSaid'),
                    {('a_in', 'a_out'): '1', ('b_in', 'b_out'): '1', ('a_out', 'b_in'): '1'})
    P['L_Tri'] = (plain('a', 'aSaid') + plain('b', 'bSaid') + plain('c', 'cSaid'),
                  {('a_in', 'a_out'): '1', ('b_in', 'b_out'): '1', ('c_in', 'c_out'): '1',
                   ('a_out', 'b_in'): '1', ('b_out', 'c_in'): '1', ('c_out', 'a_in'): '1'})
    P['L_Starve'] = (plain('a', 'aSaid') + plain('b', 'bSaid') + plain('c', 'cSaid'),
                     {('a_in', 'a_out'): '1', ('b_in', 'b_out'): '1', ('c_in', 'c_out'): '1',
                      ('a_out', 'b_in'): '1', ('b_out', 'a_in'): '1', ('c_out', 'a_in'): '1', ('c_out', 'b_in'): '1'})
    # a_in's front may be a tap, which needs no room.
    tap = lambda x: '1' if sem == 'shapes' else f'(IF Len({x}_inbox) > 0 /\\ DOMAIN Head({x}_inbox) = {{"ring"}} THEN 1 ELSE 0)'
    P['L_Starve3'] = (plain('a', 'aSaid') + plain('b', 'bSaid') + plain('c', 'cSaid'),
                      {('a_in', 'a_out'): tap('a'), ('b_in', 'b_out'): tap('b'), ('c_in', 'c_out'): '1',
                       ('a_out', 'b_in'): '1', ('b_out', 'a_in'): '1', ('c_out', 'a_in'): '1', ('c_out', 'b_in'): '1'})
    def cping(ids, pre=''):
        need = {}
        for i in ids:
            need[(f'ms_in_{i}', f'ms_out_{i}')] = '1'
            need[(f'ms_out_{i}', f'ms_in_{i}')] = '1'
        return (copies('ms', ids, 'memberSaid', pre), need)
    b1, n1 = cping(I2)
    P['C_PingOnce'] = (b1, {k: ('(IF answered THEN 0 ELSE 1)' if k[0].startswith('ms_out') else v) for k, v in n1.items()})
    for name in ['C_PingT', 'C_Ping', 'C_Remove']:
        P[name] = cping(I2)
    P['O_CPingT'] = cping(I2, pre='p')
    b, n = cping(I2)
    n = {k: ('(IF on THEN 1 ELSE 0)' if k[0].startswith('ms_out') else v) for k, v in n.items()}
    P['C_Cond'] = (b, n)
    i = 'M_NNN1'
    P['C_Drain'] = (copies('xs', I1, 'xSaid') + copies('ys', I1, 'ySaid'),
                    {(f'xs_in_{i}', f'xs_out_{i}'): '1', (f'ys_in_{i}', f'ys_out_{i}'): '1',
                     (f'xs_out_{i}', f'ys_in_{i}'): '1'})
    P['C_Tri'] = (copies('xs', I1, 'xSaid') + copies('ys', I1, 'ySaid') + copies('zs', I1, 'zSaid'),
                  {(f'xs_in_{i}', f'xs_out_{i}'): '1', (f'ys_in_{i}', f'ys_out_{i}'): '1',
                   (f'zs_in_{i}', f'zs_out_{i}'): '1', (f'xs_out_{i}', f'ys_in_{i}'): '1',
                   (f'ys_out_{i}', f'zs_in_{i}'): '1', (f'zs_out_{i}', f'xs_in_{i}'): '1'})
    P['C_Starve'] = (copies('xs', I1, 'xSaid') + copies('ys', I1, 'ySaid') + copies('zs', I1, 'zSaid'),
                     {(f'xs_in_{i}', f'xs_out_{i}'): '1', (f'ys_in_{i}', f'ys_out_{i}'): '1',
                      (f'zs_in_{i}', f'zs_out_{i}'): '1', (f'xs_out_{i}', f'ys_in_{i}'): '1',
                      (f'ys_out_{i}', f'xs_in_{i}'): '1', (f'zs_out_{i}', f'xs_in_{i}'): '1',
                      (f'zs_out_{i}', f'ys_in_{i}'): '1'})
    P['C_Target'] = (copies('ms', I1, 'memberSaid') + copies('ys', I1, 'ySaid'),
                     {(f'ms_in_{i}', f'ms_out_{i}'): '1', (f'ys_in_{i}', f'ys_out_{i}'): '1',
                      (f'ms_out_{i}', f'ms_in_{i}'): '(IF first THEN 1 ELSE 0)',
                      (f'ms_out_{i}', f'ys_in_{i}'): '(IF first THEN 0 ELSE 1)'})
    I3 = ['M_NNN1', 'M_NNN2', 'M_NNN3']
    need = {}
    for i in I3:
        need.update({(f'xs_in_{i}', f'xs_out_{i}'): '1', (f'ys_in_{i}', f'ys_out_{i}'): '1', (f'xs_out_{i}', f'ys_in_{i}'): '1'})
    P['C_DrainBig'] = (copies('xs', I3, 'xSaid') + copies('ys', I3, 'ySaid'), need)
    P['L_TriBig'] = (P['L_Tri'][0], P['L_Tri'][1], 3)
    return P

def write(outdir, p, boxes, need, cap=1):
    d = os.path.join(outdir, p)
    n = len(boxes)
    idx = {b[0]: k + 1 for k, b in enumerate(boxes)}
    case = lambda f: ' [] '.join(f'k = {k + 1} -> {f(b)}' for k, b in enumerate(boxes))
    needcases = ' [] '.join(f'(k = {idx[a]} /\\ j = {idx[b]}) -> {e}' for (a, b), e in need.items())
    used = [i for i in I2 if any(i in b[1] for b in boxes)]
    idconst = ('CONSTANTS ' + ', '.join(used) + '\n') if used else ''
    idcfg = ''.join(f'CONSTANT {i} = {i}\n' for i in used)
    labels = ', '.join(f'"{b[0]}"' for b in boxes)
    text = f"""---- MODULE RoomDef_{p} ----
EXTENDS {p}, FiniteSets
{idconst}\\* The stuck-set rule. Boxes: {labels}
Cap == {cap}
B == 1..{n}
Q(k) == CASE {case(lambda b: b[1])}
Present(k) == CASE {case(lambda b: b[2])}
Drain(k) == CASE {case(lambda b: b[3])}
\\* The room the step that takes box k's front needs in box j (0: none).
Need(k, j) == CASE {needcases} [] OTHER -> 0
\\* Room by the export's rule; the front of box k leaves before the step sends.
Room(k, j) == LET q == Len(Q(j)) - (IF j = k THEN 1 ELSE 0) IN q = 0 \\/ q + Need(k, j) <= Cap
Lacks(k, j) == Need(k, j) > 0 /\\ ~Room(k, j)
\\* Greatest fixed point: boxes that hold a message whose step lacks room in a box of the set.
RECURSIVE Shrink(_)
Shrink(S) == LET T == {{k \\in S : Len(Q(k)) > 0 /\\ \\E j \\in S : Lacks(k, j)}} IN IF T = S THEN S ELSE Shrink(T)
StuckSet == Shrink(B)
NoStuckSet == StuckSet = {{}}
\\* The same as a search over subsets (cross-check).
NoStuckSubset == ~\\E S \\in SUBSET B : S /= {{}} /\\ \\A k \\in S : Len(Q(k)) > 0 /\\ \\E j \\in S : Lacks(k, j)
SameRule == NoStuckSet <=> NoStuckSubset
\\* Every nonempty box whose step can't run lacks room somewhere (else something else holds it: busy, refusal).
RoomExplains == \\A k \\in B : Len(Q(k)) > 0 /\\ ~ENABLED Drain(k) => \\E j \\in B : Lacks(k, j)
\\* And a box that lacks room can't run.
RoomBlocks == \\A k \\in B : Len(Q(k)) > 0 /\\ (\\E j \\in B : Lacks(k, j)) => ~ENABLED Drain(k)
\\* Once flagged, each box of the set stays in it.
StaysStuck == [][\\A k \\in StuckSet : (k \\in StuckSet)']_vars
Lens == [k \\in B |-> IF Present(k) THEN Len(Q(k)) ELSE -1]
Info == <<StuckSet /= {{}}, Lens, [k \\in B |-> k \\in StuckSet], [k \\in B |-> Len(Q(k)) > 0 /\\ ~ENABLED Drain(k)]>>
====
"""
    open(os.path.join(d, f'RoomDef_{p}.tla'), 'w').write(text)
    g = f"""---- MODULE RoomG_{p} ----
EXTENDS RoomDef_{p}
VARIABLE info
InitG == Init /\\ info = Info
NextG == Next /\\ info' = Info'
SpecG == InitG /\\ [][NextG]_<<vars, info>>
====
"""
    open(os.path.join(d, f'RoomG_{p}.tla'), 'w').write(g)
    consts = [l for l in open(os.path.join(d, f'{p}.cfg')) if l.startswith('CONSTANT')] + [idcfg]
    open(os.path.join(d, f'RoomG_{p}.cfg'), 'w').write('SPECIFICATION SpecG\n' + ''.join(consts) + 'CHECK_DEADLOCK FALSE\n')
    base = [l for l in open(os.path.join(d, f'{p}.cfg'))]
    open(os.path.join(d, f'RoomDef_{p}.cfg'), 'w').write(''.join(base) + idcfg + 'INVARIANT NoStuckSet\n')
    # Checks of the rule itself: no counterexample stops, so the whole graph is seen.
    chk = ['SPECIFICATION Spec\n'] + consts + ['INVARIANT SameRule\nINVARIANT RoomBlocks\nPROPERTY StaysStuck\nCHECK_DEADLOCK FALSE\n']
    open(os.path.join(d, f'RoomChk_{p}.cfg'), 'w').write(''.join(chk))
    chk2 = ['SPECIFICATION Spec\n'] + consts + ['INVARIANT RoomExplains\nCHECK_DEADLOCK FALSE\n']
    open(os.path.join(d, f'RoomExp_{p}.cfg'), 'w').write(''.join(chk2))

if __name__ == '__main__':
    outdir, sem = sys.argv[1], sys.argv[2]
    static = sem.endswith('-static')
    sem = sem.replace('-static', '')
    P = probes(sem)
    if static:
        # A need that reads mutable state is not counted: a step whose send depends on what other steps can change
        # is never put in a stuck set by it.
        P = {k: (v[0], {e: ('0' if 'IF' in x and 'Head' not in x else x) for e, x in v[1].items()}) + tuple(v[2:]) for k, v in P.items()}
    for p in sys.argv[3:]:
        if p not in P or not os.path.exists(os.path.join(outdir, p, f'{p}.tla')):
            print('skip', p); continue
        write(outdir, p, *P[p])
