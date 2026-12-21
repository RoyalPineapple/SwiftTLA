#!/usr/bin/env python3
"""Render paired ROOT_BENCH logs as standalone, offline HTML on stdout."""

import argparse
from collections import defaultdict
from html import escape
import json
from math import isfinite
from pathlib import Path
from statistics import median

HOST_FIELDS = ("os", "logical_cpus", "physical_memory_bytes")
GRAPH_FIELDS = ("roles", "classes", "edges", "reference_states", "reference_edges",
                "root_states", "root_edges", "root_service_states", "root_service_keys")
TIME_FIELDS = ("concrete_root_ms", "preparation_ms", "root_ms")
NAMES = {"fulfillment_shared": "Shared fulfillment", "protocol_queue": "Contended journal",
         "inventory_shared": "Shared inventory", "inventory_triple": "Independent inventory scopes"}
COLORS = ("concrete", "cold", "warm")
TIME_LABELS = ("Concrete root", "Cold total", "Restored total")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def samples(log):
    pairs = defaultdict(dict)
    with log.open(encoding="utf-8") as source:
        for number, line in enumerate(source, 1):
            _, marker, payload = line.partition("ROOT_BENCH ")
            if not marker:
                continue
            try:
                row = json.loads(payload)
                require(isinstance(row, dict) and row.get("equivalent") is True,
                        "expected a benchmark sample reporting equivalence")
                require(row.get("phase") in ("cold", "warm"), "unknown cache phase")
                require(isinstance(row.get("scenario"), str) and row["scenario"], "missing scenario")
                for field in GRAPH_FIELDS + ("configuration_scale", "starts", "workers", "repetition",
                                             "discovery_states", "logical_cpus", "physical_memory_bytes"):
                    require(type(row.get(field)) is int and row[field] >= 0, f"invalid {field}")
                require(row["starts"] > 0 and row["workers"] > 0 and row["logical_cpus"] > 0,
                        "empty initial domain or worker count")
                require(isinstance(row.get("os"), str) and row["os"].strip(), "missing host OS")
                for field in TIME_FIELDS:
                    value = row.get(field)
                    require(type(value) in (float, int) and isfinite(value) and value >= 0,
                            f"invalid {field}")
                key = tuple(row[field] for field in ("scenario", "configuration_scale", "starts", "workers", "repetition"))
                require(row["phase"] not in pairs[key], f"duplicate phase for {key}")
                pairs[key][row["phase"]] = row
            except (ValueError, KeyError) as error:
                raise ValueError(f"{log}:{number}: {error}") from error
    require(pairs, f"{log}: no ROOT_BENCH sample rows")
    for key, pair in pairs.items():
        require(set(pair) == {"cold", "warm"}, f"{log}: incomplete cold/restored pair for {key}")
        cold, warm = pair["cold"], pair["warm"]
        for field in HOST_FIELDS + GRAPH_FIELDS + ("concrete_root_ms",):
            require(cold[field] == warm[field], f"{log}: cold/restored pair {key} disagrees on {field}")
        require(warm["discovery_states"] == 0, f"{log}: restored sample performed discovery")
        yield cold, warm


def read_runs(logs):
    groups = defaultdict(list)
    require(len({log.resolve() for log in logs}) == len(logs), "duplicate input files")
    for log in logs:
        for cold, warm in samples(log):
            key = tuple(cold[field] for field in ("scenario", "configuration_scale", "starts") + HOST_FIELDS)
            groups[key].append((cold, warm, log.name))
    for key, records in groups.items():
        expected = tuple(records[0][0][field] for field in GRAPH_FIELDS + ("discovery_states",))
        for cold, _, _ in records:
            require(tuple(cold[field] for field in GRAPH_FIELDS + ("discovery_states",)) == expected,
                    f"{key[:3]}: graph counts disagree across samples")
    return groups


def milliseconds(value):
    if value == 0:
        return "0"
    return f"{value:,.3f}" if value >= 0.001 else f"{value:.3g}"


def integer(value):
    return f"{value:,}"


def cells(values, tag="td"):
    return "".join(f"<{tag}>{escape(str(value))}</{tag}>" for value in values)


def bar(label, value, maximum, color, formatted):
    percentage = 100 * value / maximum if maximum else 0
    return (f'<div class="bar-row"><span>{escape(label)}</span>'
            f'<div class="track" aria-hidden="true"><div class="bar {color}" style="width:{percentage:.6f}%"></div></div>'
            f'<span class="bar-value">{escape(formatted)}</span></div>')


def panel_title(key):
    scenario, scale, starts, *_ = key
    return f"{NAMES.get(scenario, scenario)} · scale {integer(scale)} · {integer(starts)} initial states"


def timings(records):
    workers = defaultdict(list)
    for cold, warm, _ in records:
        workers[cold["workers"]].append((cold["concrete_root_ms"], cold["preparation_ms"] + cold["root_ms"],
                                         warm["preparation_ms"] + warm["root_ms"]))
    return sorted((worker, len(values), tuple(median(column) for column in zip(*values)))
                  for worker, values in workers.items())


def time_chart(records):
    rows = timings(records)
    limit = max(value for _, _, times in rows for value in times)
    result = ['<h3>Median elapsed time</h3>', '<p>Milliseconds on a common scale for all workers in this configuration.</p>',
              '<div class="axis"><span>0 ms</span><span>' + milliseconds(limit) + ' ms</span></div>']
    for worker, n, values in rows:
        result.append(f'<div class="worker"><h4>{worker} {"worker" if worker == 1 else "workers"} '
                      f'<small>{n} paired {"sample" if n == 1 else "samples"}</small></h4>')
        result.extend(bar(label, value, limit, color, milliseconds(value))
                      for label, value, color in zip(TIME_LABELS, values, COLORS))
        result.append('</div>')
    result += ['<table><caption>Timing measurements in milliseconds</caption><thead><tr>',
               cells(("Root workers", "Pairs", *TIME_LABELS), "th"), '</tr></thead><tbody>']
    for worker, n, values in rows:
        result += ['<tr>', cells((worker, n, *(milliseconds(value) for value in values))), '</tr>']
    result.append('</tbody></table>')
    return "\n".join(result)


def count_chart(first):
    fields = (("Concrete parent states", "reference_states", "concrete"),
              ("Parent keys after projection", "root_states", "warm"),
              ("Reached member states", "root_service_states", "concrete"),
              ("Reached member keys", "root_service_keys", "warm"),
              ("Open service discovery states", "discovery_states", "local"),
              ("Prepared classes across roles", "classes", "class-count"))
    limit = max(first[field] for _, field, _ in fields)
    result = ['<h3>Graph sizes</h3>', '<p>Parent exploration, linked members reached by the parent, and open service preparation each use their own counting scope. The bars share a numeric scale.</p>',
              '<div class="axis count-axis"><span>0</span><span>' + integer(limit) + '</span></div>']
    for title, block in (("Parent graph", fields[:2]), ("Linked members in reached parent states", fields[2:4]),
                         ("Open service preparation", fields[4:])):
        result.append(f'<div class="worker"><h4>{title}</h4>')
        result.extend(bar(label, first[field], limit, color, integer(first[field])) for label, field, color in block)
        result.append('</div>')
    result += ['<p class="note">Discovery counts distinct states across cold local analyses. Prepared classes, local edges, and reached member counts are summed over declared linked roles. A family shared by several roles contributes discovery work once.</p>',
               '<table><caption>Graph measurements</caption><thead><tr>', cells(("Scope", "States or keys", "Labeled edges"), "th"), '</tr></thead><tbody>']
    measurements = (("Concrete parent", first["reference_states"], first["reference_edges"]),
                    ("Projected parent", first["root_states"], first["root_edges"]),
                    ("Reached linked members", first["root_service_states"], None),
                    ("Projected reached members", first["root_service_keys"], None),
                    ("Cold open service discovery", first["discovery_states"], None),
                    ("Prepared local classes and source edges", first["classes"], first["edges"]))
    for label, count, edges in measurements:
        result += ['<tr>', cells((label, integer(count), integer(edges) if edges is not None else "—")), '</tr>']
    result += ['</tbody></table>', '<p class="note">Parent edge counts represent distinct labeled arcs. The local edge total describes the unreduced service graphs across roles.</p>']
    return "\n".join(result)


STYLE = """
:root { color-scheme: light; font-family: system-ui, -apple-system, sans-serif; color: #17212b; background: #f4f6f7; }
* { box-sizing: border-box; }
body { max-width: 1050px; margin: auto; padding: 2rem 1.4rem; line-height: 1.5; }
h1 { font-size: clamp(1.7rem, 3.8vw, 2.6rem); margin: 0 0 .4rem; }
h2 { font-size: 1.55rem; margin: 0 0 .25rem; }
h3 { font-size: 1.22rem; margin: 1.8rem 0 .3rem; }
h4 { font-size: 1rem; margin: 0 0 .3rem; }
p { margin: .25rem 0 .9rem; color: #435465; }
small, .note { color: #516476; font-size: .85rem; }
section { margin: 1rem 0; padding: 1.45rem; border: 1px solid #d5dde3; background: #fff; border-radius: .65rem; }
.controls { display: flex; flex-wrap: wrap; align-items: center; gap: .65rem; padding: .8rem 0; }
select { font: inherit; max-width: 100%; padding: .55rem; border: 1px solid #8296a7; border-radius: .25rem; background: #fff; }
legend, label { font-weight: 650; }
.controls[hidden], section[hidden] { display: none; }
.worker { margin: .75rem 0; }
.worker small { font-weight: normal; margin-left: .35rem; }
.axis { display: flex; justify-content: space-between; font-size: .78rem; color: #526476; margin: 0 7rem 0 12rem; }
.axis.count-axis { margin-left: 15rem; }
.bar-row { display: grid; grid-template-columns: 11rem minmax(0, 1fr) 6rem; align-items: center; gap: .75rem; min-height: 1.9rem; font-size: .9rem; }
.counts .bar-row { grid-template-columns: 14rem minmax(0, 1fr) 6rem; }
.track { height: .85rem; background: #edf1f4; border-radius: .2rem; overflow: hidden; }
.bar { height: 100%; border-radius: .18rem; }
.concrete { background: #3e6081; }
.cold { background: #b26631; }
.warm { background: #23776c; }
.local { background: #765d9d; }
.class-count { background: #b19dce; }
.bar-value { text-align: right; font-variant-numeric: tabular-nums; }
table { width: 100%; border-collapse: collapse; font-size: .9rem; margin: 1rem 0; font-variant-numeric: tabular-nums; }
caption { text-align: left; font-weight: 650; margin-bottom: .35rem; }
th, td { padding: .48rem .6rem; border-bottom: 1px solid #dde4e9; text-align: right; }
th:first-child, td:first-child { text-align: left; }
th { background: #f1f5f7; }
footer { margin: 1.4rem 0; }
@media (max-width: 620px) {
  body { padding: 1rem .7rem; }
  section { padding: .85rem; }
  .bar-row, .counts .bar-row { grid-template-columns: minmax(0, 1fr) 5rem; gap: .3rem; }
  .bar-row > span:first-child { grid-column: 1 / -1; }
  .bar-value { grid-column: 2; grid-row: 2; }
  .axis, .axis.count-axis { margin: 0 5.3rem 0 0; }
  th, td { padding: .35rem .25rem; }
}
@media print { body { max-width: none; background: #fff; padding: 0; } section[hidden] { display: block; } section { break-inside: avoid; } .controls { display: none; } * { print-color-adjust: exact; } }
"""


def render(groups):
    ordered = sorted(groups.items())
    print('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">')
    print('<title>SwiftTLA root search benchmark</title><style>' + STYLE + '</style></head><body>')
    print('<header><h1>SwiftTLA root search benchmark</h1>')
    print('<p>Each pair contains one concrete root measurement, one cold linked preparation and root measurement, and one restored linked preparation and root measurement. Totals add preparation and root time before taking the median.</p>')
    print('<p>Workers apply to root traversal. Preparation uses one worker. These measurements cover the benchmarked check phases, with full <code>#check</code> execution, witness replay, validation, and build time outside the timing comparison.</p>')
    total = sum(len(records) for _, records in ordered)
    print(f'<p><strong>{integer(total)} paired samples</strong> across {integer(len(ordered))} configurations. Each pair counts its shared concrete measurement once.</p></header>')
    print('<div class="controls" hidden><label for="configuration">Configuration</label><select id="configuration"><option value="all">Show all configurations</option>')
    for index, (key, _) in enumerate(ordered):
        print(f'<option value="panel-{index}">{escape(panel_title(key))} · {escape(str(key[4]))} logical CPUs · {escape(str(key[3]))}</option>')
    print('</select></div>')
    for index, (key, records) in enumerate(ordered):
        _, _, starts, os, cpus, ram = key
        first = records[0][0]
        logs = ", ".join(sorted({entry[2] for entry in records}))
        print(f'<section class="configuration" id="panel-{index}">')
        print(f'<h2>{escape(panel_title(key))}</h2><p>{escape(os)} · {integer(cpus)} logical CPUs · {ram / 2**30:.1f} GiB RAM · {first["roles"]} linked roles</p>')
        print(time_chart(records))
        print('<div class="counts">' + count_chart(first) + '</div>')
        print(f'<p class="note">Input logs {escape(logs)}. All included rows reported equivalence and had matching cold and restored samples.</p></section>')
    print('<footer><p class="note">Every displayed sample includes both cache phases. The graph values and timings come from the supplied benchmark records.</p></footer>')
    print('''<script>
const selector = document.querySelector('#configuration');
const controls = document.querySelector('.controls');
controls.hidden = false;
selector.addEventListener('change', () => {
  document.querySelectorAll('.configuration').forEach(panel => {
    panel.hidden = selector.value !== 'all' && panel.id !== selector.value;
  });
});
</script></body></html>''')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        render(read_runs(args.logs))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
