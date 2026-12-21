from pathlib import Path
import json,csv,statistics as st,sys,itertools
base=Path(sys.argv[1])
logs=sorted([p for p in base.glob("*.log") if p.stem.isdigit()])
runs=[]
workloads={"independent_families":"8 independent leaves","compatible_scopes":"1 leaf, 8 reductions","combined_width":"4 leaves, 16 reductions","combined_root":"Combined root","three_levels":"Three levels","inventory_shared":"Shared Inventory","inventory_triple":"Three Inventories"}
for log in logs:
    contents=log.read_text()
    if "Test run with" not in contents or "failed after" in contents or "recorded an issue" in contents: continue
    batch=[]
    for line in contents.splitlines():
        if 'LINKED_BENCH ' not in line: continue
        r = json.loads(line.split('LINKED_BENCH ')[-1])
        assert r['equivalent'] is True
        r['run']=log.stem
        r['total_ms']=r['preparation_ms']+r.get('root_ms',0)
        batch.append(r)
    if not batch: continue
    assert len({(r['scenario'],r['phase'],r['workers']) for r in batch})==len(batch)==56
    print(log.name,[r['workers'] for r in batch[:8:2]])
    runs.extend(batch)
if not runs: sys.exit()
for phase in ('cold','warm'):
    print(phase)
    for k in workloads:
        setrows=[r for r in runs if r['scenario']==k and r['phase']==phase]
        assert len({tuple(r.get(v) for v in ('classes','discovery_states','roles','edges','partitions','cache_hits','root_states','root_edges','reference_states','reference_edges')) for r in setrows})==1
        series=[[r['total_ms'] for r in setrows if r['workers']==n] for n in (1,2,4,8)]
        ts=list(map(st.median,series))
        print(k,' '.join('%.2f'%v for v in ts),' '.join('%.2fx'%(ts[0]/v) for v in ts[1:]),'wins',sum(t<s for t,s in zip(series[-1],series[0])), 'prep',' '.join('%.3f'%st.median(r['preparation_ms'] for r in setrows if r['workers']==n) for n in (1,2,4,8)))
if len(sys.argv)>2:
    with open(sys.argv[2],"w") as f:
        writer=csv.DictWriter(f, fieldnames=['run','scenario','phase','workers','total_ms','preparation_ms']+sorted(set().union(*(x.keys() for x in runs))-{'run','scenario','phase','workers','total_ms','preparation_ms'}))
        writer.writeheader(); writer.writerows(runs)
