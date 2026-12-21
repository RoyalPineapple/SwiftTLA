#!/usr/bin/env python3
"""Verify RootSearchBenchmarkTests coverage and print Markdown timing and work tables."""

# Run from a stable checkout. Each guarded process rotates the start of the worker order.
#   logs=$(mktemp -d)
#   git rev-parse HEAD > "$logs/revision"
#   swift --version > "$logs/toolchain"
#   (
#       set -e
#       run=0
#       for order in 1,2,4,8 2,4,8,1 4,8,1,2 8,1,2,4 1,2,4,8; do
#           run=$((run + 1))
#           SWIFTTLA_ROOT_BENCH=1 SWIFTTLA_ROOT_BENCH_WORKERS="$order" \
#               scripts/local-validation.sh swiftpm-test RootSearchBenchmarkTests 4 --release \
#               > "$logs/$run.log" 2>&1
#       done
#       python3 scripts/summarize-root-search.py "$logs"/{1,2,3,4,5}.log
#   )
# Match --scenarios, --workers and --repetitions to SWIFTTLA_ROOT_BENCH_SCENARIOS,
# SWIFTTLA_ROOT_BENCH_WORKERS and SWIFTTLA_ROOT_BENCH_REPETITIONS for subset runs.

import argparse
from itertools import product
import json
import math
from statistics import median


SCENARIOS = ("fulfillment_shared", "protocol_queue", "inventory_triple", "inventory_shared")
PHASES = ("cold", "warm")
WORKERS = (1, 2, 4, 8)
HOST = ("os", "logical_cpus", "physical_memory_bytes")
GRAPH = ("configuration_scale", "roles", "classes", "edges", "root_states", "root_edges",
         "reference_states", "reference_edges", "starts", "root_service_states", "root_service_keys")
WORK = ("analyses", "discovery_states", "partitions", "cache_hits")
TIMES = ("concrete_root_ms", "preparation_ms", "root_ms", "validation_ms")


def sample_key(row):
    if not isinstance(row, dict) or row.get("equivalent") is not True:
        raise ValueError("expected a sample with equivalent=true")
    if not isinstance(row.get("os"), str) or not row["os"].strip():
        raise ValueError("missing OS description")
    if row.get("scenario") not in SCENARIOS or row.get("phase") not in PHASES:
        raise ValueError("unknown scenario or phase")
    counts = GRAPH + WORK + ("workers", "repetition", "cache_bytes", *HOST[1:])
    if row.get("process_peak_rss_bytes") is not None:
        counts += ("process_peak_rss_bytes",)
    for field in counts:
        value = row.get(field)
        if type(value) is not int or value < 0:
            raise ValueError(f"invalid {field} count {value!r}")
    for field in TIMES:
        value = row.get(field)
        if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
            raise ValueError(f"invalid {field} timing {value!r}")
    if not (0 < row["root_states"] <= row["reference_states"]
            and 0 < row["root_service_keys"] <= row["root_service_states"]
            and 0 < row["starts"] <= row["reference_states"]):
        raise ValueError("invalid root, start or service counts")
    if row["phase"] == "warm":
        if any(row[field] for field in WORK[:3]) or row["cache_hits"] != row["roles"]:
            raise ValueError("expected all roles loaded and no warm discovery or partition work")
    elif row["cache_hits"] or not all(row[field] for field in WORK[:3]):
        raise ValueError("expected cold discovery and partition work without hits")
    return row["scenario"], row["phase"], row["workers"], row["repetition"]


def read_log(stream, expected):
    rows = {}
    for number, line in enumerate(stream, 1):
        _, marker, payload = line.partition("ROOT_BENCH ")
        if not marker:
            continue
        try:
            row = json.loads(payload)
            key = sample_key(row)
            if key not in expected:
                raise ValueError(f"unexpected sample {key}")
            if key in rows:
                raise ValueError(f"duplicate sample {key}")
            rows[key] = row
        except (ValueError, OverflowError) as error:
            raise ValueError(f"{stream.name}:{number} {error}") from error
    missing = expected.difference(rows)
    if missing:
        raise ValueError(f"{stream.name} missing {len(missing)} samples, including {min(missing)}")
    for (scenario, phase, workers, rep), row in rows.items():
        if phase == "cold" and row["concrete_root_ms"] != rows[scenario, "warm", workers, rep]["concrete_root_ms"]:
            raise ValueError(f"{stream.name} inconsistent concrete timing for {scenario}, {workers} workers, rep {rep}")
    return rows


def consistent(rows, fields, label):
    values = {tuple(row[field] for field in fields) for row in rows}
    if len(values) != 1:
        raise ValueError(f"{label} disagrees on {fields} across samples {values}")
    return values.pop()


def table(headings, rows):
    print()
    for cells in (headings, ["---"] * len(headings), *rows):
        print("| " + " | ".join(map(str, cells)) + " |")


def samples(values):
    return ", ".join(map(str, values))


def summarize(runs, scenarios, workers, repetitions):
    rows = [row for run in runs for row in run.values()]
    os, cpus, ram = consistent(rows, HOST, "host")
    work, results, raw = [], [], []
    for scenario in scenarios:
        graph = consistent((row for row in rows if row["scenario"] == scenario), GRAPH, scenario)
        for phase in PHASES:
            groups = {w: [run[scenario, phase, w, rep] for run in runs for rep in range(repetitions)]
                      for w in workers}
            group_rows = [row for group in groups.values() for row in group]
            counts = consistent(group_rows, WORK, f"{scenario} {phase}")
            sizes = sorted({row["cache_bytes"] for row in group_rows})
            work.append((scenario, phase, *counts, *graph, samples(sizes)))
            measurements = {}
            for w, group in groups.items():
                concrete, prep, root, validation = ([row[field] for row in group] for field in TIMES)
                total = [p + r for p, r in zip(prep, root)]
                if phase == "cold":
                    measurements.setdefault("concrete root", {})[w] = concrete
                measurements.setdefault(f"{phase} root", {})[w] = root
                measurements.setdefault(f"{phase} total", {})[w] = total
                raw.append((scenario, phase, w, samples(concrete) if phase == "cold" else "—",
                            samples(prep), samples(root), samples(validation)))
            for name, groups in measurements.items():
                serial = groups.get(1)
                for w, values in groups.items():
                    duration = median(values)
                    speedup = wins = "—"
                    if serial and w != 1:
                        if duration:
                            speedup = f"{median(serial) / duration:.3f}×"
                            if duration > median(serial):
                                speedup += " (slower)"
                        wins = f"{sum(x < y for x, y in zip(values, serial))}/{len(values)}"
                    results.append((scenario, name, w, f"{duration:.3f}", f"{min(values):.3f}–{max(values):.3f}",
                                    speedup, wins))

    print(f"{os}, {cpus} logical CPUs, {ram} bytes of physical memory.")
    print(f"All {len(rows)} expected samples reported equivalence. "
          f"Logs × repetitions × scenarios × phases × worker counts = "
          f"{len(runs)} × {repetitions} × {len(scenarios)} × {len(PHASES)} × {len(workers)}.")
    peaks = [max(row.get("process_peak_rss_bytes") or 0 for row in run.values()) for run in runs]
    print("Cumulative process peak RSS by log (bytes) " + samples(p or "unavailable" for p in peaks) + ".")
    print("Workers apply to root traversal. Preparation uses one worker. Total adds preparation to root time "
          "within each sample. Validation and replay are separate. Each cold and warm pair shares one concrete run.")
    print("Speedups divide the one-worker median by each median. Wins count faster samples paired by log and repetition.")
    table(("Scenario", "Measurement", "Workers", "Median ms", "Range ms", "Speedup", "Paired wins"), results)
    print("\nGraph counts agree across workers and cache phases. Local classes and edges sum over roles.")
    print("Service states and keys count positions reached at the root before and after projection, summed over roles.")
    table(("Scenario", "Cache", "Analyses", "Discovery states", "Partitions", "Hits", "Scale", "Roles", "Classes",
           "Local edges", "Root states", "Root edges", "Reference states", "Reference edges",
           "Starts", "Service states", "Service keys", "Cache bytes"), work)
    print("\nRaw wall times in milliseconds follow log and repetition order.")
    table(("Scenario", "Cache", "Workers", "Concrete root", "Preparation", "Root", "Validation"), raw)


def selection(value, choices):
    selected = value.split(",")
    result = tuple(item for item in choices if str(item) in selected)
    if len(result) != len(selected):
        raise ValueError(f"expected a comma-separated subset of {choices}, got {value!r}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repetitions", type=int, default=1, help="expected repetitions per log")
    parser.add_argument("--scenarios", default=",".join(SCENARIOS), help="expected comma-separated scenario names")
    parser.add_argument("--workers", default="1,2,4,8", help="expected comma-separated worker limits")
    parser.add_argument("logs", nargs="+", type=argparse.FileType("r", encoding="utf-8"), help="one log per process")
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    if len({log.name for log in args.logs}) != len(args.logs):
        parser.error("provide each process log only once")
    try:
        scenarios = selection(args.scenarios, SCENARIOS)
        workers = selection(args.workers, WORKERS)
        expected = set(product(scenarios, PHASES, workers, range(args.repetitions)))
        summarize([read_log(log, expected) for log in args.logs], scenarios, workers, args.repetitions)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
