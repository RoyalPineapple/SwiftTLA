#!/usr/bin/env python3
"""Check LinkedPreparationBenchmarkTests coverage and print Markdown tables."""

# From a stable checkout on macOS, collect five fresh release test processes.
# Rotate the worker order across runs. Each run must include all four counts.
#
#   logs=$(mktemp -d)
#   git rev-parse HEAD > "$logs/revision"
#   swift --version > "$logs/toolchain"
#   (
#       set -e
#       run=0
#       for order in 1,2,4,8 2,4,8,1 4,8,1,2 8,1,2,4 1,2,4,8; do
#           run=$((run + 1))
#           SWIFTTLA_LINKED_BENCH=1 SWIFTTLA_LINKED_BENCH_REPETITIONS=1 \
#               SWIFTTLA_LINKED_BENCH_WORKERS="$order" \
#               scripts/local-validation.sh swiftpm-test LinkedPreparationBenchmarkTests 1 --release \
#               > "$logs/$run.log" 2>&1
#       done
#       python3 scripts/summarize-linked-preparation.py "$logs"/{1,2,3,4,5}.log
#   )
#
# For N repetitions within each process, pass the same N to --repetitions.
# Keep debug and release logs separate. The 1 before --release specifies build
# jobs. Each log records cumulative RSS for one process across all scenarios.

import argparse
from itertools import product
import json
import math
from statistics import median


ISOLATED = ("compatible_scopes", "independent_families", "combined_width")
COMPOSED = ("combined_root", "three_levels", "inventory_shared", "inventory_triple")
PHASES = ("cold", "warm")
WORKERS = (1, 2, 4, 8)
HOST = ("os", "logical_cpus", "physical_memory_bytes")
GRAPH = ("roles", "classes", "edges")
ROOT = ("root_states", "root_edges", "reference_states", "reference_edges")
WORK = ("analyses", "discovery_states", "partitions", "cache_hits")


def sample_key(row):
    if not isinstance(row, dict) or row.get("equivalent") is not True:
        raise ValueError("expected a sample with equivalent=true")
    scenario, phase = row.get("scenario"), row.get("phase")
    if scenario not in ISOLATED + COMPOSED or phase not in PHASES:
        raise ValueError(f"unknown scenario or phase {scenario!r} {phase!r}")
    if not isinstance(row.get("os"), str) or not row["os"].strip():
        raise ValueError("missing OS description")
    counts = GRAPH + WORK + ("workers", "repetition", "cache_bytes", *HOST[1:])
    times = ("preparation_ms", "validation_ms")
    if scenario in COMPOSED:
        counts += ROOT
        times += ("root_ms",)
    elif any(row.get(field) is not None for field in (*ROOT, "root_ms")):
        raise ValueError(f"unexpected root data for {scenario}")
    if row.get("process_peak_rss_bytes") is not None:
        counts += ("process_peak_rss_bytes",)
    for field in counts:
        value = row.get(field)
        if type(value) is not int or value < 0:
            raise ValueError(f"invalid {field} count {value!r}")
    for field in times:
        value = row.get(field)
        if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
            raise ValueError(f"invalid {field} timing {value!r}")
    return scenario, phase, row["workers"], row["repetition"]


def read_run(stream, repetitions):
    expected = set(product(ISOLATED + COMPOSED, PHASES, WORKERS, range(repetitions)))
    rows = {}
    for line_number, line in enumerate(stream, 1):
        _, marker, payload = line.partition("LINKED_BENCH ")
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
            raise ValueError(f"{stream.name}:{line_number} {error}") from error
    missing = expected.difference(rows)
    if missing:
        raise ValueError(f"{stream.name} missing {len(missing)} samples, including {min(missing)}")
    return rows


def consistent(rows, fields, label):
    values = {tuple(row[field] for field in fields) for row in rows}
    if len(values) != 1:
        raise ValueError(f"{label} disagrees on {fields} across samples {values}")
    return values.pop()


def speedup(baseline, measured):
    if not measured:
        return "—"
    return f"{baseline / measured:.3f}×" + (" (slower)" if measured > baseline else "")


def samples(values):
    return ", ".join(map(str, values)) or "—"


def table(headings, rows):
    print()
    for cells in (headings, ["---"] * len(headings), *rows):
        print("| " + " | ".join(map(str, cells)) + " |")


def summarize(runs, repetitions):
    all_rows = [row for run in runs for row in run.values()]
    os, cpus, ram = consistent(all_rows, HOST, "host")
    work, timings = [], []
    for scenario in ISOLATED + COMPOSED:
        composed = scenario in COMPOSED
        graph = consistent((row for row in all_rows if row["scenario"] == scenario),
                           GRAPH + (ROOT if composed else ()), scenario)
        if not composed:
            graph += ("—",) * len(ROOT)
        for phase in PHASES:
            groups = [[run[scenario, phase, workers, rep] for run in runs for rep in range(repetitions)]
                      for workers in WORKERS]
            phase_rows = [row for group in groups for row in group]
            counts = consistent(phase_rows, WORK, f"{scenario} {phase}")
            sizes = sorted({row["cache_bytes"] for row in phase_rows})
            work.append((scenario, phase, *counts, *graph, samples(sizes)))
            for workers, rows in zip(WORKERS, groups):
                prep = [row["preparation_ms"] for row in rows]
                root = [row["root_ms"] for row in rows] if composed else []
                combined = [p + r for p, r in zip(prep, root)] if composed else prep
                validation = [row["validation_ms"] for row in rows]
                prep_ms, total_ms = median(prep), median(combined)
                if workers == 1:
                    serial_prep, serial_total = prep_ms, total_ms
                timings.append((scenario, phase, workers, samples(prep), f"{prep_ms:.6g}",
                                speedup(serial_prep, prep_ms), samples(root), f"{median(root):.6g}" if root else "—",
                                f"{total_ms:.6g}", f"{min(combined):.6g}–{max(combined):.6g}",
                                speedup(serial_total, total_ms), samples(validation), f"{median(validation):.6g}"))

    print(f"{os}, {cpus} logical CPUs, {ram} bytes of physical memory.")
    print(f"All {len(all_rows)} expected samples reported equivalence. "
          f"Logs × repetitions × scenarios × phases × worker counts = "
          f"{len(runs)} × {repetitions} × {len(ISOLATED + COMPOSED)} × {len(PHASES)} × {len(WORKERS)}.")
    peaks = [max(row.get("process_peak_rss_bytes") or 0 for row in run.values()) for run in runs]
    print("Process peak RSS by log (bytes) " + samples(peak or "unavailable" for peak in peaks) + ".")
    if all(peaks):
        print(f"Median process peak RSS was {median(peaks)} bytes (range {min(peaks)}–{max(peaks)}).")
    print("Work counts agree across workers. Classes and edges are sums over roles. Cache bytes count distinct handles.")
    table(("Scenario", "Cache", "Analyses", "Discovery states", "Partitions", "Hits",
           "Roles", "Classes", "Edges", "Root states", "Root edges", "Reference states", "Reference edges",
           "Cache bytes"), work)
    print("\nWall times are in milliseconds, in log and repetition order. Speedups compare medians to one worker.")
    print("Total adds preparation and root per sample. Isolated cases time preparation alone. Validation is separate.")
    table(("Scenario", "Cache", "Workers", "Prep samples", "Prep median", "Prep speedup", "Root samples",
           "Root median", "Total median", "Total range", "Total speedup", "Validation samples", "Validation median"),
          timings)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repetitions", type=int, default=1, help="expected repetitions per log (default 1)")
    parser.add_argument("logs", nargs="+", type=argparse.FileType("r", encoding="utf-8"), help="one log per process")
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    if len({log.name for log in args.logs}) != len(args.logs):
        parser.error("provide each process log only once")
    try:
        summarize([read_run(log, args.repetitions) for log in args.logs], args.repetitions)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
