#!/usr/bin/env python3
"""Independently sanity-check RootSearchBenchmarkTests output (stdlib only).

Read ROOT_BENCH lines from raw logs, or one benchmark sample per JSONL line.
Each input file represents one process with the requested scenario/worker/rep grid.
"""

import argparse
from collections import defaultdict, deque
from itertools import product
import json
from math import comb, isfinite
from pathlib import Path
from statistics import median


SCENARIOS = ("fulfillment_shared", "protocol_queue", "inventory_triple", "inventory_shared")
WORKERS = (1, 2, 4, 8)
PHASES = ("cold", "warm")
HOST = ("os", "logical_cpus", "physical_memory_bytes")
GRAPH = ("roles", "classes", "edges", "root_states", "root_edges", "reference_states",
         "reference_edges", "root_service_states", "root_service_keys", "starts")
COUNTS = GRAPH + ("workers", "repetition", "configuration_scale", "analyses",
                  "discovery_states", "partitions", "cache_hits", "cache_bytes",
                  "logical_cpus", "physical_memory_bytes")
TIMES = ("concrete_root_ms", "preparation_ms", "root_ms", "validation_ms")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_values(row, values):
    for key, expected in values.items():
        require(row.get(key) == expected, f"{key}={row.get(key)!r}; independently expected {expected}")


def one_request_fifo(skus, audits):
    """Independent four-step abstraction of two clients and one shared FIFO."""
    def outgoing(snapshot):
        clients, pending, replies, occupied, audit = snapshot
        for i, (phase, sku, granted) in enumerate(clients):
            if phase == 0:
                for choice in range(skus):
                    next_clients = list(clients)
                    next_clients[i] = (1, choice, None)
                    yield (("send", i, choice), (tuple(next_clients), pending + ((i, choice),),
                                                replies, occupied, audit))
            elif phase == 2:
                next_clients = list(clients)
                next_clients[i] = (3, sku, granted)
                yield (("resume", i), (tuple(next_clients), pending, replies, occupied, audit))
        if pending:
            i, sku = pending[0]
            for choice in range(audits):
                yield (("serve", i), (clients, pending[1:], replies + ((i, sku not in occupied),),
                                      occupied | {sku}, choice))
        if replies:
            i, granted = replies[0]
            next_clients = list(clients)
            next_clients[i] = (2, next_clients[i][1], granted)
            yield (("deliver", i), (tuple(next_clients), pending, replies[1:], occupied, audit))

    start = (((0, None, None),) * 2, (), (), frozenset(), 0)
    seen, todo, arcs = {start}, deque([start]), set()
    while todo:
        source = todo.popleft()
        for label, target in outgoing(source):
            arcs.add((source, label, target))
            if target not in seen:
                seen.add(target)
                todo.append(target)
    return len(seen), len(arcs)


def check_counts(row):
    scenario, scale, phase = (row[k] for k in ("scenario", "configuration_scale", "phase"))
    starts = row["starts"]
    # The independent algebra below uses the current fixtures' action domains and
    # initial states. Archive edges count each distinct interaction to a successor.
    if scenario == "fulfillment_shared":
        require(4 <= scale <= 12, f"invalid fulfillment skuCount {scale}")
        # Seed SKUs and the three buyer SKUs are disjoint. Every subset of seed
        # SKUs starts a root. Two buyers can reserve at most two of their three.
        require(starts > 0 and not starts & (starts - 1), "fulfillment starts must be a power of two")
        require(starts <= 1 << (scale - 3), "too many seed subsets for fulfillment SKU domain")
        local_subsets = 1 << scale
        local_states = 1 + 4 * (local_subsets - 1)
        reached_subsets_per_start = sum(comb(3, size) for size in range(3))
        concrete_service = starts * (1 + 4 * (reached_subsets_per_start - 1))
        projected_service = starts * reached_subsets_per_start
        check_values(row, {"roles": 1, "classes": local_subsets,
                           "edges": local_states * scale * 4,
                           "root_service_states": concrete_service,
                           "root_service_keys": projected_service})
        require(row["root_states"] < row["reference_states"], "fulfillment produced no root contraction")
        cold_work = (1, local_states, 1)
    elif scenario == "protocol_queue":
        require(6 <= scale <= 13, f"invalid journal depth {scale}")
        # Full binary history tree. Each node has a read edge returning its own
        # history, so every history is its own class. Root writers append at most
        # three 0s and three 1s, giving every prefix of all such interleavings.
        local_states = (1 << (scale + 1)) - 1
        root_histories = sum(comb(a + b, a) for a, b in product(range(4), repeat=2))
        check_values(row, {"roles": 1, "classes": local_states, "edges": 2 * local_states - 1,
                           "starts": 1, "root_service_states": root_histories,
                           "root_service_keys": root_histories,
                           "root_states": row["reference_states"], "root_edges": row["reference_edges"]})
        cold_work = (1, local_states, 1)
    elif scenario == "inventory_triple":
        # TripleScope: reserve-only twice and remove-only once, one union discovery
        # and two separate partitions. Existing independently checked graph counts
        # are at RootSearchTests.swift:111-124 and TripleScopeTests.swift:67-84.
        check_values(row, {"configuration_scale": 3, "roles": 3, "classes": 6, "edges": 18,
                           "starts": 1, "root_service_states": 9, "root_service_keys": 6,
                           "reference_states": 512, "reference_edges": 1344,
                           "root_states": 320, "root_edges": 816})
        cold_work = (1, 3, 2)
    else:
        # ReducedInventoryTests.swift:20-26, 133. Two operations from every
        # concrete service state, with two distinct audit outcomes apiece.
        check_values(row, {"configuration_scale": 2, "roles": 1, "classes": 2, "edges": 12,
                           "starts": 1, "root_service_states": 3, "root_service_keys": 2,
                           "reference_states": 57, "root_states": 31, "root_edges": 44})
        cold_work = (1, 3, 1)
    counts = cold_work if phase == "cold" else (0, 0, 0)
    check_values(row, dict(zip(("analyses", "discovery_states", "partitions"), counts)))
    check_values(row, {"cache_hits": 0 if phase == "cold" else row["roles"]})
    require(row["cache_bytes"] > 0, "expected a persisted archive")
    require(0 < row["root_states"] <= row["reference_states"], "invalid root state counts")
    require(0 < row["root_edges"] <= row["reference_edges"], "invalid root arc counts")
    require(0 < row["root_service_keys"] <= row["root_service_states"], "invalid service counts")
    require(0 < starts <= row["root_states"], "invalid root starts")


def sample_key(row):
    require(isinstance(row, dict), "expected JSON object")
    require(row.get("equivalent") is True, "benchmark did not report equivalence")
    require(row.get("scenario") in SCENARIOS and row.get("phase") in PHASES, "unknown scenario/phase")
    require(isinstance(row.get("os"), str) and row["os"].strip(), "missing host OS")
    for field in COUNTS:
        value = row.get(field)
        require(type(value) is int and value >= 0, f"invalid nonnegative integer {field}={value!r}")
    for field in TIMES:
        value = row.get(field)
        require(type(value) in (float, int) and isfinite(value) and value > 0,
                f"invalid positive measurement {field}={value!r}")
    check_counts(row)
    return row["scenario"], row["phase"], row["workers"], row["repetition"]


def load(path, expected):
    rows = {}
    with path.open(encoding="utf-8") as source:
        for number, line in enumerate(source, 1):
            _, marker, payload = line.partition("ROOT_BENCH ")
            if not marker:
                payload = line.lstrip()
                if not payload.startswith("{"):
                    continue
            try:
                row = json.loads(payload)
                if not marker and "scenario" not in row:
                    continue
                key = sample_key(row)
                require(key in expected, f"unexpected sample {key}")
                require(key not in rows, f"duplicate sample {key}")
                rows[key] = row
            except (ValueError, KeyError) as error:
                raise ValueError(f"{path}:{number}: {error}") from error
    require(rows.keys() == expected,
            f"{path}: missing {len(expected - rows.keys())} samples, first {min(expected - rows.keys(), default=None)}")
    for key, cold in rows.items():
        if key[1] != "cold":
            continue
        warm = rows[(key[0], "warm", key[2], key[3])]
        for field in GRAPH + HOST + ("configuration_scale", "concrete_root_ms", "cache_bytes"):
            require(cold[field] == warm[field], f"{path}: {key} cold/warm disagree on {field}")
    for scenario in {key[0] for key in expected}:
        values = {tuple(row[field] for field in GRAPH + HOST + ("configuration_scale",))
                  for key, row in rows.items() if key[0] == scenario}
        require(len(values) == 1, f"{path}: {scenario} graph or host differs between samples")
    return rows


def measurement(row, mode):
    if mode == "concrete":
        return row["concrete_root_ms"]
    if mode == "root":
        return row["root_ms"]
    if mode == "total":
        return row["preparation_ms"] + row["root_ms"]
    raise ValueError(mode)


def ratios(reference, measured):
    require(len(reference) == len(measured) and len(reference) > 0, "unpaired timing series")
    return (median(reference) / median(measured), median(a / b for a, b in zip(reference, measured)),
            sum(b < a for a, b in zip(reference, measured)))


def check_scaling(groups, workers):
    per_start = defaultdict(set)
    root_fields = ("root_states", "root_edges", "reference_states", "reference_edges")
    for (scenario, _scale, starts), runs in groups.items():
        if scenario not in ("fulfillment_shared", "protocol_queue"):
            continue
        row = runs[0]["cold", workers[0]]
        if scenario == "fulfillment_shared":
            # Seed subsets persist unchanged under the buyers' disjoint input
            # domain. Each has the same root graph and remains a different key.
            require(all(row[key] % starts == 0 for key in root_fields),
                    "fulfillment root counts must be multiples of the seed subset count")
        # Journal's six total appends are unchanged by a capacity above six.
        per_start[scenario].add(tuple(row[key] // starts for key in root_fields))
    for scenario, counts in per_start.items():
        require(len(counts) == 1, f"{scenario}: root counts violate independent cross-scale prediction {counts}")


def summary(groups, workers):
    check_scaling(groups, workers)
    for (scenario, scale, starts), runs in sorted(groups.items()):
        common = {tuple(run["cold", workers[0]][field] for field in GRAPH + HOST) for run in runs}
        require(len(common) == 1, f"{scenario}/{scale}/{starts}: cross-process graph or host mismatch")
        row = runs[0]["cold", workers[0]]
        print(f"\n{scenario}: scale={scale}, starts={starts}, samples per worker={len(runs)}")
        print(f"  Root {row['reference_states']} -> {row['root_states']} states, "
              f"{row['reference_edges']} -> {row['root_edges']} distinct arcs; "
              f"service {row['root_service_states']} -> {row['root_service_keys']}")
        if scenario in ("fulfillment_shared", "inventory_shared"):
            skus, audits = (3, 4) if scenario == "fulfillment_shared" else (1, 2)
            expected = tuple(n * starts for n in one_request_fifo(skus, audits) + one_request_fifo(skus, 1))
            observed = tuple(row[field] for field in ("reference_states", "reference_edges", "root_states", "root_edges"))
            print(f"  Independent four-step FIFO model (concrete states/arcs, projected states/arcs): {expected}")
            print(f"  Abstract model comparison: {'matches' if observed == expected else 'DIFFERS; inspect generated process framing'}")
        print("  mode             workers   median ms   range ms             speedup   paired ratio   wins")
        for phase, mode in (("cold", "concrete"), ("cold", "root"), ("warm", "root"),
                            ("cold", "total"), ("warm", "total")):
            baseline = [measurement(run[phase, 1], mode) for run in runs] if 1 in workers else None
            label = "concrete" if mode == "concrete" else f"{phase} {mode}"
            for w in workers:
                values = [measurement(run[phase, w], mode) for run in runs]
                stat = "                 —"
                if baseline and w != 1:
                    speed, paired, wins = ratios(baseline, values)
                    stat = f"{speed:8.3f}x {paired:12.3f}x {wins:5d}/{len(values)}"
                print(f"  {label:18} {w:4d} {median(values):11.3f} "
                      f"{min(values):9.3f}..{max(values):9.3f} {stat}")
        print("  Reduction total vs same-worker concrete (ratio of medians; paired ratio; paired wins):")
        for phase, w in product(PHASES, workers):
            baseline = [measurement(run["cold", w], "concrete") for run in runs]
            totals = [measurement(run[phase, w], "total") for run in runs]
            speed, paired, wins = ratios(baseline, totals)
            print(f"    {phase:4} workers={w:<2} {speed:7.3f}x {paired:7.3f}x {wins}/{len(runs)}")


def selection(raw, valid):
    values = tuple(raw.split(","))
    require(len(set(values)) == len(values) and set(values).issubset({str(x) for x in valid}),
            f"selection {raw!r} must be a unique comma-separated subset of {valid}")
    return tuple(value for value in valid if str(value) in values)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scenarios", default=",".join(SCENARIOS))
    parser.add_argument("--workers", default=",".join(map(str, WORKERS)))
    parser.add_argument("--repetitions", type=int, default=1)
    parser.add_argument("logs", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        scenarios = selection(args.scenarios, SCENARIOS)
        workers = selection(args.workers, WORKERS)
        require(args.repetitions > 0, "repetitions must be positive")
        require(len({path.resolve() for path in args.logs}) == len(args.logs), "duplicate input files")
        expected = set(product(scenarios, PHASES, workers, range(args.repetitions)))
        groups = defaultdict(list)
        for path in args.logs:
            rows = load(path, expected)
            for scenario, repetition in product(scenarios, range(args.repetitions)):
                run = {(phase, w): rows[scenario, phase, w, repetition] for phase, w in product(PHASES, workers)}
                row = run["cold", workers[0]]
                groups[scenario, row["configuration_scale"], row["starts"]].append(run)
        summary(groups, workers)
        print(f"\nPASS: {len(args.logs) * len(expected)} actual samples; no missing or duplicate rows.")
        print("Worker timing pairs are within process/repetition. Total = preparation + root, excluding replay/validation.")
        print("Concrete measurements shared by cold/warm are counted once. Peak RSS is cumulative and omitted here.")
        print("These checks validate recorded counts and timing arithmetic; they cannot independently establish graph parity or worker execution.")
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
