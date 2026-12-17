#!/usr/bin/env python3
"""Compare exact and 64-bit fingerprint state comparison with the Release validation CLI.

measure runs the CLI on this host and writes every raw sample as JSON.
decide reads one measurement from macOS and one from Linux and applies the fixed cost rule.
It refuses when a sample is missing, an outcome differs or a labeled graph differs.
"""

import argparse
from fractions import Fraction
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time


SCHEMA = "swifttla.state-comparison-benchmark.v1"
MODES = ("fingerprint64", "exact")
CASES = ("hour-clock", "binary-search", "token-ring", "bakery", "nano-medium")
# A check through a view always compares exactly, so its two settings must agree and have no costs to compare.
VIEW_CASES = {"nano-medium"}
CORRECTNESS_ONLY = {"hour-clock"} | VIEW_CASES
HOSTS = ("Darwin", "Linux")
MINIMUM_SAMPLES = 5
# The owner fixed this ratio before any measurement. It is not an option.
MAXIMUM_RATIO = Fraction(120, 100)
COSTS = ("searchMilliseconds", "peakResidentBytes")
CHECK_LINE = re.compile(
    r"^native check (?P<case>\S+): (?P<verdicts>.*); states=(?P<states>\d+) edges=(?P<edges>\d+) "
    r"identity=(?P<identity>\S+) comparison=(?P<comparison>\S+)(?: .*)?; search exhausted; "
    r"search=(?P<seconds>\d+)\.(?P<fraction>\d{3}) s prepare=\d+\.\d{3} s$", re.MULTILINE)
GRAPH_FOOTER = struct.Struct(">B8QB32s")
DIGEST_BYTES = 16


def parse_check(output, case_id):
    """Read the one result line that `native check` prints for a case."""
    lines = [match for match in CHECK_LINE.finditer(output) if match["case"] == case_id]
    if len(lines) != 1:
        raise ValueError("the CLI did not print one exhausted result")
    line = lines[0]
    return {
        "comparison": line["comparison"],
        "searchMilliseconds": int(line["seconds"]) * 1000 + int(line["fraction"]),
        "outcome": {"identity": line["identity"], "verdicts": line["verdicts"],
                    "states": int(line["states"]), "edges": int(line["edges"])},
    }


def graph_digest(data, case_id):
    """Digest the labeled graph by state content, so discovery order and numbering do not matter."""
    case = case_id.encode("utf-8")
    header = b"STLAGRF2\x02" + struct.pack(">I", len(case)) + case + bytes(4)
    end = len(data) - GRAPH_FOOTER.size
    if not data.startswith(header) or end < len(header):
        raise ValueError("not a native graph for this case")
    marker, states, initials, edges, excluded, unsupported, violations, deadlocks, reached, completion, checksum = (
        GRAPH_FOOTER.unpack_from(data, end))
    if marker != 255 or excluded or unsupported or completion != 0:
        raise ValueError("the native graph is not complete")
    if checksum != hashlib.sha256(memoryview(data)[:end]).digest():
        raise ValueError("the native graph checksum does not match")

    offset = len(header)

    def take(layout):
        nonlocal offset
        values = struct.unpack_from(layout, data, offset)
        offset += struct.calcsize(layout)
        return values

    def field():
        nonlocal offset
        size, = take(">I")
        value = data[offset:offset + size]
        offset += size
        return value

    def digest(*parts):
        result = hashlib.blake2b(digest_size=DIGEST_BYTES)
        for part in parts:
            result.update(struct.pack(">I", len(part)))
            result.update(part)
        return result.digest()

    keys, actions = [], {}
    total = 0
    seen = {2: 0, 3: 0, 6: 0, 7: 0, 8: 0, 9: 0, 10: 0}
    seen_initials = 0
    while offset < end:
        kind, = take(">B")
        if kind == 1:
            identifier, = take(">I")
            actions[identifier] = field()
            field()
            continue
        if kind == 2:
            identifier, initial = take(">QB")
            if identifier != len(keys):
                raise ValueError("native graph states are out of order")
            keys.append(digest(field()))
            seen_initials += initial
            record = digest(b"state", keys[-1], bytes([initial]))
        elif kind == 3:
            source, action, target = take(">QIQ")
            record = digest(b"edge", keys[source], actions[action], keys[target])
        elif kind in (6, 8):
            # The first recorded predecessor depends on search order. The finding and its state do not.
            record = digest(b"finding", bytes([kind]), field(), digest(field()))
            take(">QI")
        elif kind == 7:
            state, = take(">Q")
            record = digest(b"deadlock", keys[state])
        elif kind == 9:
            # The concrete state that a view key stands for.
            state, = take(">Q")
            record = digest(b"representative", keys[state], digest(field()))
        elif kind == 10:
            record = digest(b"finding representative", digest(field()))
        else:
            raise ValueError(f"unexpected native graph record {kind}")
        seen[kind] += 1
        total = (total + int.from_bytes(record, "big")) % (1 << (8 * DIGEST_BYTES))
    counts = (seen[2], seen_initials, seen[3], seen[6], seen[7], seen[8])
    if offset != end or counts != (states, initials, edges, violations, deadlocks, reached):
        raise ValueError("native graph records do not match the recorded counts")
    return {"states": states, "initialStates": initials, "edges": edges, "digest": f"{total:032x}"}


def is_count(value, minimum=0):
    return type(value) is int and value >= minimum


def case_reasons(case_id, record):
    """Every reason this host's record for a case cannot support a decision."""
    reasons = []
    runs = record.get("samples")
    if not isinstance(runs, list) or not all(isinstance(run, dict) for run in runs):
        return ["samples are missing"]
    if [run.get("mode") for run in runs] != [MODES[index % 2] for index in range(len(runs))]:
        reasons.append("runs do not alternate between modes")
    identity = "view" if case_id in VIEW_CASES else "full-snapshot"
    used = {mode: "exact" if case_id in VIEW_CASES else mode for mode in MODES}
    outcomes = []
    for mode in MODES:
        selected = [run for run in runs if run.get("mode") == mode]
        if [run.get("warmup") for run in selected] != [True] + [False] * (len(selected) - 1) or not selected:
            reasons.append(f"{mode} needs one warm-up before its samples")
        if len(selected) - 1 < MINIMUM_SAMPLES:
            reasons.append(f"{mode} has fewer than {MINIMUM_SAMPLES} samples")
        for run in selected:
            if run.get("failure") is not None:
                reasons.append(f"a {mode} run failed: {run['failure']}")
            elif not isinstance(run.get("outcome"), dict) or not is_count(run.get("searchMilliseconds")) \
                    or not is_count(run.get("peakResidentBytes"), 1):
                reasons.append(f"a {mode} run has no complete measurement")
            elif run.get("comparison") != used[mode] or run["outcome"].get("identity") != identity:
                reasons.append(f"a {mode} run used a different state comparison")
            else:
                outcomes.append(run["outcome"])
    if any(outcome != outcomes[0] for outcome in outcomes):
        reasons.append("outcomes differ")

    graphs = record.get("graphs")
    graphs = graphs if isinstance(graphs, dict) else {}
    complete = []
    for mode in MODES:
        graph = graphs.get(mode)
        if not isinstance(graph, dict) or graph.get("failure") is not None \
                or not isinstance(graph.get("graph"), dict) or not isinstance(graph.get("report"), dict):
            reasons.append(f"{mode} has no complete labeled graph")
        elif graph.get("comparison") != used[mode]:
            reasons.append(f"the {mode} graph used a different state comparison")
        else:
            complete.append(graph)
    if len(complete) == 2:
        if complete[0]["graph"] != complete[1]["graph"]:
            reasons.append("labeled graphs differ")
        if complete[0]["report"] != complete[1]["report"]:
            reasons.append("graph outcomes differ")
        if outcomes and any(complete[0]["graph"].get(name) != outcomes[0].get(name) for name in ("states", "edges")):
            reasons.append("the labeled graph and the timed runs differ in size")
    return reasons


def case_costs(record):
    """Medians and ratios of the measured runs, without the warm-ups."""
    costs = {}
    for cost in COSTS:
        medians = {mode: statistics.median(Fraction(run[cost]) for run in record["samples"]
                                           if run["mode"] == mode and not run["warmup"]) for mode in MODES}
        costs[cost] = medians
    return costs


def decide(measurements):
    """Apply the rule to one measurement per host. Any gap or difference refuses the decision."""
    reasons, hosts, misses = [], {}, []
    for host in HOSTS:
        count = sum(1 for item in measurements if item.get("host", {}).get("system") == host)
        if count != 1:
            reasons.append(f"{host}: expected one measurement, found {count}")
    if any(item.get("schema") != SCHEMA for item in measurements):
        reasons.append("a measurement has an unsupported schema")
    if len({item.get("revision") for item in measurements}) != 1 or not all(item.get("revision") for item in measurements):
        reasons.append("the measurements are not from one recorded revision")
    for item in measurements:
        host = item.get("host", {}).get("system")
        cases = item.get("cases")
        cases = cases if isinstance(cases, dict) else {}
        for unknown in sorted(set(cases) - set(CASES)):
            reasons.append(f"{host} {unknown}: not a benchmark case")
        for case_id in CASES:
            record = cases.get(case_id)
            found = case_reasons(case_id, record) if isinstance(record, dict) else ["the case is missing"]
            if not found:
                summary = {}
                for cost, medians in case_costs(record).items():
                    entry = {mode: float(medians[mode]) for mode in MODES}
                    if medians["fingerprint64"] > 0:
                        entry["ratio"] = float(medians["exact"] / medians["fingerprint64"])
                    if case_id not in CORRECTNESS_ONLY:
                        if medians["fingerprint64"] == 0:
                            found.append(f"{cost} is below the CLI's resolution")
                        else:
                            entry["withinLimit"] = medians["exact"] <= MAXIMUM_RATIO * medians["fingerprint64"]
                            if not entry["withinLimit"]:
                                misses.append(f"{host} {case_id}: {cost}")
                    summary[cost] = entry
                hosts.setdefault(str(host), {})[case_id] = summary
            reasons.extend(f"{host} {case_id}: {reason}" for reason in found)
    decision = "refused" if reasons else "fingerprint64" if misses else "exact"
    return {"schema": SCHEMA + ".decision", "maximumRatio": float(MAXIMUM_RATIO), "decision": decision,
            "refusals": reasons, "overLimit": misses, "medians": hosts}


def run_process(command, cwd, timeout):
    """Run one process and return its status, wall time, peak resident bytes and output."""
    with tempfile.TemporaryFile() as output:
        started = time.monotonic_ns()
        process = subprocess.Popen(command, cwd=cwd, stdout=output, stderr=subprocess.STDOUT)
        expired = threading.Event()

        def stop():
            expired.set()
            process.kill()

        timer = threading.Timer(timeout, stop)
        timer.start()
        try:
            _, status, usage = os.wait4(process.pid, 0)
        finally:
            timer.cancel()
        elapsed = time.monotonic_ns() - started
        process.returncode = -os.WTERMSIG(status) if os.WIFSIGNALED(status) else os.WEXITSTATUS(status)
        output.seek(0)
        text = output.read().decode("utf-8", "replace")
    # macOS reports bytes and Linux reports KiB.
    scale = 1 if platform.system() == "Darwin" else 1024
    return {"exitCode": process.returncode, "timedOut": expired.is_set(), "processNanoseconds": elapsed,
            "peakResidentBytes": usage.ru_maxrss * scale, "output": text}


def failure_of(result, timeout):
    if result["timedOut"]:
        return f"exceeded {timeout} s"
    if result["exitCode"] != 0:
        return f"exit {result['exitCode']}: {result['output'].strip()[-500:]}"
    return None


def measure_sample(validator, root, case_id, mode, warmup, budget):
    command = [str(validator), "native", "check", "--case", case_id,
               "--maximum-states", str(budget["maximumStates"]), "--comparison", mode]
    result = run_process(command, root, budget["timeoutSeconds"])
    sample = {"mode": mode, "warmup": warmup, "arguments": command[1:], "exitCode": result["exitCode"],
              "processNanoseconds": result["processNanoseconds"], "peakResidentBytes": result["peakResidentBytes"]}
    failure = failure_of(result, budget["timeoutSeconds"])
    if failure is None:
        try:
            sample.update(parse_check(result["output"], case_id))
        except ValueError as error:
            failure = str(error)
    if failure is not None:
        sample["failure"] = failure
    return sample


def measure_graph(validator, root, case_id, mode, budget):
    with tempfile.TemporaryDirectory() as directory:
        output = Path(directory) / "native"
        command = [str(validator), "native", "run", "--case", case_id, "--output", str(output),
                   "--maximum-states", str(budget["maximumStates"]), "--comparison", mode]
        failure = failure_of(run_process(command, root, budget["timeoutSeconds"]), budget["timeoutSeconds"])
        if failure is not None:
            return {"failure": failure}
        try:
            report = json.loads((output / case_id / "report.json").read_text(encoding="utf-8"))
            comparison = report.pop("search")["comparison"]
            with gzip.open(output / case_id / "machine.bin.gz", "rb") as stream:
                graph = graph_digest(stream.read(), case_id)
        except (OSError, EOFError, ValueError, KeyError, IndexError, TypeError, struct.error) as error:
            return {"failure": f"{type(error).__name__}: {error}"}
        return {"comparison": comparison, "report": report, "graph": graph}


def budgets(root):
    """The state and time budgets that the validation workflow uses for these cases."""
    manifest = json.loads((root / "Verification/FiniteGraph/cases.json").read_text(encoding="utf-8"))
    declared = {case["id"]: case for case in manifest["cases"]}
    return {case_id: {"maximumStates": max(10_000_000, declared[case_id]["exploration"]["maximumStateLimit"]),
                      "timeoutSeconds": max(1800, declared[case_id]["timeoutSeconds"])} for case_id in CASES}


def measure(validator, root, samples):
    def git(*arguments):
        return subprocess.run(["git", *arguments], cwd=root, check=True, capture_output=True, text=True).stdout.strip()

    if samples < MINIMUM_SAMPLES:
        raise ValueError(f"at least {MINIMUM_SAMPLES} samples are required")
    validator = validator.resolve(strict=True)
    if "release" not in {part.lower() for part in validator.parts}:
        raise ValueError("pass tlc-validate from a Release build folder")
    if platform.system() not in HOSTS:
        raise ValueError("this host is neither macOS nor Linux")
    if git("status", "--porcelain"):
        raise ValueError("the checkout has uncommitted changes")
    limits = budgets(root)
    cases = {}
    # Time every case before reading a graph. Linux counts this process's own peak against a new child.
    for case_id in CASES:
        runs = [measure_sample(validator, root, case_id, mode, index == 0, limits[case_id])
                for index in range(samples + 1) for mode in MODES]
        cases[case_id] = {"budget": limits[case_id], "samples": runs}
    for case_id in CASES:
        cases[case_id]["graphs"] = {mode: measure_graph(validator, root, case_id, mode, limits[case_id])
                                    for mode in MODES}
    return {"schema": SCHEMA, "revision": git("rev-parse", "HEAD"),
            "validatorSHA256": hashlib.sha256(validator.read_bytes()).hexdigest(),
            "host": {"system": platform.system(), "release": platform.release(), "machine": platform.machine(),
                     "processors": os.cpu_count()},
            "cases": cases}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    measuring = commands.add_parser("measure", help="run the benchmark on this host")
    measuring.add_argument("--validator", type=Path, required=True, help="tlc-validate from a Release build")
    measuring.add_argument("--output", type=Path, required=True, help="new file for the raw JSON")
    measuring.add_argument("--samples", type=int, default=MINIMUM_SAMPLES, help="measured runs per mode, at least 5")
    deciding = commands.add_parser("decide", help="apply the rule to raw measurements")
    deciding.add_argument("measurements", type=Path, nargs="+", help="raw JSON from macOS and from Linux")
    args = parser.parse_args()
    try:
        if args.command == "measure":
            root = Path(__file__).resolve().parent.parent
            if args.output.exists():
                raise ValueError("the output file already exists")
            result = measure(args.validator, root, args.samples)
            args.output.write_text(json.dumps(result, indent=2, allow_nan=False) + "\n", encoding="utf-8")
            return 0
        measurements = [json.loads(path.read_text(encoding="utf-8")) for path in args.measurements]
        if not all(isinstance(item, dict) and isinstance(item.get("host"), dict) for item in measurements):
            raise ValueError("a measurement is not a benchmark record")
        result = decide(measurements)
        print(json.dumps(result, indent=2, allow_nan=False))
        return 2 if result["decision"] == "refused" else 0
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(2, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    sys.exit(main())
