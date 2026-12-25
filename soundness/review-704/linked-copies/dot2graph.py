import re, sys
# usage: dot2graph.py in.dot out.graph
text = open(sys.argv[1]).read()
nodes = {}; starts = set(); edges = set()
for m in re.finditer(r'^(-?\d+) \[label="(.*?)"(,style = filled|,tooltip=.*?)?\];?$', text, re.M):
    nid, lab, extra = m.group(1), m.group(2), m.group(3) or ''
    lab = lab.replace('\\n', '\n').replace('\\\\', '\\').replace('\\"', '"')
    fields = []
    for line in lab.split('\n'):
        line = line.strip()
        if not line: continue
        mm = re.match(r'/\\ (\w+) = (.*)$', line)
        if mm: fields.append((mm.group(1), re.sub(r'\s', '', mm.group(2))))
        else: fields[-1] = (fields[-1][0], fields[-1][1] + re.sub(r'\s', '', line))
    nodes[nid] = ','.join(f'{k}={v}' for k, v in sorted(fields))
    if 'style = filled' in extra: starts.add(nid)
for m in re.finditer(r'^(-?\d+) -> (-?\d+) \[label="([^"]*)"', text, re.M):
    a, b, l = m.groups()
    edges.add((a, re.sub(r'\(.*', '', l), b))
out = set(nodes[s] for s in starts)
for a, l, b in edges: out.add(f'{nodes[a]} -{l}-> {nodes[b]}')
open(sys.argv[2], 'w').write('\n'.join(sorted(out)) + '\n')
print(len(nodes), len(starts), len(edges), file=sys.stderr)
