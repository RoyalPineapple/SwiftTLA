#!/usr/bin/env python3
"""Reads a TLC -dump dot graph of a Room_<P> wrapper (each state carries
info = <<flag, <<len_1..len_n>>, <<inS_1..inS_n>>, <<blocked_1..blocked_n>>>>), and compares the stuck-set flag with
the ground truth: box k is NEVER in state s when it holds a message (len >= 1) and no path from s takes its front
(a step where its length drops and the box still exists; -1 = the box does not exist)."""
import re, sys, json
from collections import defaultdict, deque

def parse_info(label):
    i = label.find('info = <<')
    if i < 0:
        raise SystemExit('no info in label: ' + label[:200])
    j = i + len('info = '); depth = 0; k = j
    while True:
        if label.startswith('<<', k): depth += 1; k += 2; continue
        if label.startswith('>>', k):
            depth -= 1; k += 2
            if depth == 0: break
            continue
        k += 1
    s = label[j:k].replace('<<', '[').replace('>>', ']').replace('TRUE', 'true').replace('FALSE', 'false')
    return json.loads(s)

def main(path):
    text = open(path).read()
    nodes, edges = {}, defaultdict(set)
    init = set()
    for m in re.finditer(r'^(-?\d+) \[label="((?:[^"\\]|\\.)*)"(,style = filled)?', text, re.M):
        nodes[m.group(1)] = parse_info(m.group(2).replace('\\n', '\n'))
        if m.group(3): init.add(m.group(1))
    for m in re.finditer(r'^(-?\d+) -> (-?\d+)', text, re.M):
        if m.group(1) != m.group(2):
            edges[m.group(1)].add(m.group(2))
    rev = defaultdict(set)
    for a, bs in edges.items():
        for b in bs: rev[b].add(a)
    n = len(next(iter(nodes.values()))[1])
    never = {s: set() for s in nodes}
    for k in range(n):
        # States with a step that takes box k's front.
        takes = {a for a, bs in edges.items() for b in bs
                 if nodes[b][1][k] >= 0 and nodes[b][1][k] < nodes[a][1][k]}
        # A step that removes the box (its copy) discards its messages: paths through it deliver none of them.
        cut = lambda p, x: nodes[p][1][k] >= 0 and nodes[x][1][k] < 0
        can = set(takes); q = deque(takes)
        while q:
            x = q.popleft()
            for p in rev[x]:
                if p not in can and not cut(p, x): can.add(p); q.append(p)
        for s, info in nodes.items():
            if info[1][k] >= 1 and s not in can: never[s].add(k)
    flagged = {s for s, i in nodes if False} if False else {s for s, i in nodes.items() if i[0]}
    neverS = {s for s in nodes if never[s]}
    deadlocks = {s for s in nodes if not edges[s]}
    false_flags = flagged - neverS
    misses = neverS - flagged
    boxwise_extra = sum(1 for s, i in nodes.items() for k in range(n) if i[2][k] and k not in never[s])
    boxwise_miss = sum(1 for s, i in nodes.items() for k in range(n) if (k in never[s]) and not i[2][k])
    # Is the flag closed under steps, with each box of S still in S?
    open_steps = sum(1 for a in flagged for b in edges[a]
                     if any(nodes[a][2][k] and not nodes[b][2][k] for k in range(n)))
    print(json.dumps({
        'states': len(nodes), 'edges': sum(len(v) for v in edges.values()), 'deadlocks': len(deadlocks),
        'flagged': len(flagged), 'never_deliver_states': len(neverS),
        'flagged_not_never (false alarm)': len(false_flags), 'never_not_flagged (miss)': len(misses),
        'box_in_S_but_deliverable': boxwise_extra, 'box_never_but_not_in_S': boxwise_miss,
        'steps_leaving_S': open_steps,
    }))
    if misses:
        s = sorted(misses)[0]
        print('example miss: lens', nodes[s][1], 'never boxes', sorted(never[s]), 'blocked', nodes[s][3])
    if false_flags:
        s = sorted(false_flags)[0]
        print('example false flag: lens', nodes[s][1], 'S', nodes[s][2])

main(sys.argv[1])
