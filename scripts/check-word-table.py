#!/usr/bin/env python3
"""Checks every row of the word table against real Swift and against TLC.

For each row of Tests/GateTests/WordTable/rows.txt this
  1. runs the expression as plain Swift on every combination of small values, built with and
     without optimisation; a run that stops the program is recorded as a crash at that point;
  2. exports the same expression through the gate as a TLA+ definition;
  3. asks TLC, one ASSUME a point, that the definition gives Swift's value, and that the
     exported `_defined` condition is false exactly where Swift crashed.
A row that starts with `~` may also be "not defined" where Swift did not crash: Swift stopped
early over a set, in an order a set does not fix.

Needs: swiftc, the export tool (EXPORT_TOOL or `swift run swifttla-export`), java and TLC_JAR.
"""
from concurrent.futures import ThreadPoolExecutor
from functools import partial
import os
import re
import resource
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROWS = os.path.join(ROOT, "Tests/GateTests/WordTable/rows.txt")

UNIVERSE = {
    "Int": "[-2, -1, 0, 1, 2, 3]",
    "Bool": "[false, true]",
    "Set<Int>": "[[], [-1], [0], [2], [-1, 0], [-1, 2], [0, 2], [-1, 0, 2]]",
    "[Int]": "[[], [1], [2], [1, 1], [1, 2], [2, 1], [2, 2], [1, 2, 1], [2, 1, 1], [2, 2, 1], [1, 2, 2]]",
    "[Int: Int]": "[[:], [0: 5], [0: 6], [1: 5], [1: 6], [0: 5, 1: 5], [0: 5, 1: 6], [0: 6, 1: 5], [0: 6, 1: 6]]",
    "Int?": "[nil, 0, 1]",
}

PRELUDE = r'''
import Foundation

protocol TLAText { var tla: String { get } }
extension Int: TLAText { var tla: String { String(self) } }
extension Bool: TLAText { var tla: String { self ? "TRUE" : "FALSE" } }
extension Set: TLAText where Element == Int { var tla: String { "{" + sorted().map(\.tla).joined(separator: ", ") + "}" } }
extension Array: TLAText where Element == Int { var tla: String { "<<" + map(\.tla).joined(separator: ", ") + ">>" } }
extension Dictionary: TLAText where Key == Int, Value == Int {
    var tla: String { isEmpty ? "<<>>" : "(" + keys.sorted().map { "\($0) :> \(self[$0]!)" }.joined(separator: " @@ ") + ")" }
}
extension Optional: TLAText where Wrapped == Int { var tla: String { map(\.tla) ?? "None" } }

func say(_ text: String) { FileHandle.standardOutput.write(text.data(using: .utf8)!) }
let row = Int(CommandLine.arguments[1])!
let from = Int(CommandLine.arguments[2])!
var point = 0
'''


def read_rows():
    rows = []
    for line in open(ROWS):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        match = re.fullmatch(r"(~?)\s*\((.*?)\) -> (.+?) : (.+)", line)
        if not match:
            sys.exit(f"rows.txt: cannot read `{line}`")
        parameters = [tuple(part.strip() for part in one.split(":", 1)) for one in re.split(r",\s*(?=\w+:)", match.group(2))]
        for _, kind in parameters:
            if kind not in UNIVERSE:
                sys.exit(f"rows.txt: no values for `{kind}` in `{line}`")
        rows.append({"loose": bool(match.group(1)), "parameters": parameters, "result": match.group(3), "body": match.group(4), "text": line})
    return rows


def signature(index, row):
    return f"func w{index}(" + ", ".join(f"{name}: {kind}" for name, kind in row["parameters"]) + f") -> {row['result']} {{ {row['body']} }}"


def swift_program(rows):
    out = [PRELUDE]
    for index, row in enumerate(rows):
        out.append(signature(index, row))
    for index, row in enumerate(rows):
        out.append(f"if row == {index} {{")
        depth = "    "
        for name, kind in row["parameters"]:
            out.append(f"{depth}for {name} in {UNIVERSE[kind]} as [{kind}] {{")
            depth += "    "
        arguments = " + \", \" + ".join(f"{name}.tla" for name, _ in row["parameters"])
        calls = ", ".join(f"{name}: {name}" for name, _ in row["parameters"])
        out.append(f"{depth}if point >= from {{ say({arguments} + \"\\t\"); say(w{index}({calls}).tla + \"\\n\") }}")
        out.append(f"{depth}point += 1")
        for _ in row["parameters"]:
            depth = depth[:-4]
            out.append(depth + "}")
        out.append("}")
    return "\n".join(out) + "\n"


def run_swift(binary, index):
    """[(arguments, value or None for a crash)] for one row."""
    results = []
    # A crash is an expected answer here; the backtrace Swift would print for each one takes seconds.
    env = dict(os.environ, SWIFT_BACKTRACE="enable=no")
    while True:
        done = subprocess.run([binary, str(index), str(len(results))], capture_output=True, text=True, env=env)
        lines = done.stdout.split("\n")
        for line in lines[:-1]:
            arguments, value = line.split("\t")
            results.append((arguments, value))
        if done.returncode == 0:
            return results
        if not lines[-1].endswith("\t"):
            sys.exit(f"row {index}: Swift stopped where no point was being worked out:\n{done.stderr}")
        results.append((lines[-1][:-1], None))


def tlc(folder, module, config):
    env = dict(os.environ)
    env.pop("JAVA_TOOL_OPTIONS", None)
    done = subprocess.run(
        [os.environ.get("JAVA", "java"), "-cp", os.environ["TLC_JAR"], "tlc2.TLC", "-workers", "1", "-config", config, module],
        cwd=folder, capture_output=True, text=True, env=env)
    return done.stdout + done.stderr


def main():
    rows = read_rows()
    work = tempfile.mkdtemp(prefix="word-table-")
    source = os.path.join(work, "words.swift")
    open(source, "w").write(swift_program(rows))
    swiftc = os.environ.get("SWIFTC", "swiftc")
    # These probes deliberately crash. Keep the trap status and output without writing core dumps.
    _, hard_core_limit = resource.getrlimit(resource.RLIMIT_CORE)
    resource.setrlimit(resource.RLIMIT_CORE, (0, hard_core_limit))
    workers = min(3, os.cpu_count() or 1)
    runs = []
    for mode in ["-Onone", "-O"]:
        binary = os.path.join(work, "words" + mode)
        started = time.monotonic()
        print(f"Building Swift word table ({mode})", flush=True)
        subprocess.run([swiftc, mode, source, "-o", binary], check=True)
        print(f"Built in {time.monotonic() - started:.1f}s; checking {len(rows)} rows with {workers} workers", flush=True)
        started = time.monotonic()
        # Each subprocess owns its row, including its cursor after a crash. map preserves the original row order.
        with ThreadPoolExecutor(max_workers=workers) as pool:
            results = list(pool.map(partial(run_swift, binary), range(len(rows))))
        print(f"Checked {mode} rows in {time.monotonic() - started:.1f}s", flush=True)
        runs.append(results)
    # A loose row may differ from run to run, so every run's answer is put to TLC. Any other row
    # gives one answer.
    observed = []
    for index, row in enumerate(rows):
        if not row["loose"] and runs[0][index] != runs[1][index]:
            sys.exit(f"`{row['text']}` gives different results with and without optimisation")
        seen = []
        for run in runs:
            seen += [one for one in run[index] if one not in seen]
        observed.append(seen)

    model = os.path.join(work, "Words.swift")
    with open(model, "w") as file:
        file.write("@TLAModel struct Words {\n    private(set) var unused = 0\n")
        for index, row in enumerate(rows):
            file.write("    private " + signature(index, row) + "\n")
        file.write("}\n")
    tool = os.environ.get("EXPORT_TOOL")
    command = [tool] if tool else ["swift", "run", "--package-path", ROOT, "swifttla-export"]
    print("Exporting all word-table definitions", flush=True)
    subprocess.run(command + ["--output", work, model], check=True, stdout=subprocess.DEVNULL)
    exported = open(os.path.join(work, "Words.tla")).read()

    lines = ["---- MODULE WordsCheck ----", "EXTENDS Words, Integers, Sequences, FiniteSets, TLC"]
    where = {}
    points = crashes = 0
    for index, row in enumerate(rows):
        can_crash = f"\nw{index}_defined(" in exported
        for arguments, value in observed[index]:
            points += 1
            defined = f"w{index}_defined({arguments})"
            if value is None:
                crashes += 1
                if not can_crash:
                    sys.exit(f"`{row['text']}` stops Swift at ({arguments}) and the export has no condition for it")
                lines.append(f"ASSUME ~{defined}")
            elif can_crash and row["loose"]:
                lines.append(f"ASSUME {defined} => w{index}({arguments}) = {value}")
            elif can_crash:
                lines.append(f"ASSUME {defined} /\\ w{index}({arguments}) = {value}")
            else:
                lines.append(f"ASSUME w{index}({arguments}) = {value}")
            where[len(lines)] = f"`{row['text']}` at ({arguments}): Swift gives {value if value is not None else 'a crash'}"
    lines.append("====")
    open(os.path.join(work, "WordsCheck.tla"), "w").write("\n".join(lines) + "\n")
    log = tlc(work, "WordsCheck.tla", "Words.cfg")
    if "No error has been found" not in log:
        match = re.search(r"line (\d+), col \d+ to line \d+, col \d+ of module WordsCheck", log)
        told = where.get(int(match.group(1))) if match else None
        print(log[-3000:])
        sys.exit(f"TLC disagrees with Swift: {told or 'see the log above'}\n(files in {work})")

    # The control: one more assumption that is false. If TLC still finishes clean, this check
    # would not have noticed a wrong row either.
    control = lines[:-1] + ["ASSUME 1 + 1 = 3", "===="]
    open(os.path.join(work, "WordsCheck.tla"), "w").write("\n".join(control) + "\n")
    log = tlc(work, "WordsCheck.tla", "Words.cfg")
    if "No error has been found" in log or f"line {len(control) - 1}," not in log:
        sys.exit("The control failed: TLC did not report an assumption that is false.")
    print(f"{len(rows)} rows, {points} points, {crashes} crashes in Swift: TLC agrees at every point, and the control is caught.")


if __name__ == "__main__":
    main()
