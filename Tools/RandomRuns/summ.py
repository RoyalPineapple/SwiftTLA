import re,sys,statistics as st
for plant in sys.argv[1:]:
    rows={}
    for line in open(f'results/sweep-{plant}.txt'):
        d=dict(re.findall(r'(\w+)=([^\s]+)',line))
        rows.setdefault(d['picker'],[]).append((float(d['time']), int(d['steps']), 'FOUND' in line, int(d.get('length',0)), int(d.get('shortened',0)), float(d.get('shortenTime',0))))
    for p,r in sorted(rows.items()):
        f=[x for x in r if x[2]]
        print(f"bug{plant} {p:8} found {len(f)}/{len(r)} time median {st.median([x[0] for x in r]):.2f}s max {max(x[0] for x in r):.2f}s steps median {st.median([x[1] for x in r]):.0f} len median {st.median([x[3] for x in f]) if f else 0} short median {st.median([x[4] for x in f]) if f else 0} shortTime median {st.median([x[5] for x in f]) if f else 0:.1f}")
