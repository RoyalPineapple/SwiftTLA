#!/usr/bin/env python3
"""Seeded bugs: deliberate defects that the gate must catch.

A seed is one exact text replacement in one product file. It measures the
checks, not the product: if a seed is applied and the named test still passes,
the checks have a hole.

  seeds.py check                 every seed is well formed and its text occurs exactly once
  seeds.py list [--json]         seed ids
  seeds.py apply ID              apply one seed to this checkout (use a scratch checkout)
  seeds.py run ID                apply ID, run the tests, and require that they FAIL
  seeds.py report DIR            print a table from the result files in DIR; fail if a seed survived

`run` restores the file afterwards and writes .build/seeds/ID.json. Exit status:
0 the seed was caught (tests ran and failed, or the build refused the seeded
code with a compiler error: outcome `caught-at-build`), 1 the seed survived
(tests passed with the bug in place), 3 nothing ran and no compiler error was
reported.
A seed with an `expect_test` runs only that test; one without runs the whole
pull-request test leg, and the result records which tests failed.
"""
import json
import os
import pathlib
import re
import signal
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SEEDS = ROOT / "Verification" / "Seeds" / "seeds.json"
FIELDS = {"id", "construct", "file", "find", "replace", "expect_layer", "expect_test", "why"}
LAYERS = {"tests", "differential", "corpus"}
# The command CI's ordinary test leg runs.
TEST_COMMAND = [
    "swift", "test", "--configuration", "debug",
    "-Xswiftc", "-assert-config", "-Xswiftc", "Debug",
    "-Xswiftc", "-warnings-as-errors", "-j", "3", "--no-parallel",
]
# The product's test target, which is what the automatic check runs.
WHOLE_LEG = ["--filter", "SwiftTLATests"]
RESULTS = ROOT / ".build" / "seeds"
# The pull-request test leg takes about 50 minutes in CI.
TIMEOUT_SECONDS = 90 * 60


def fail(message):
    print(f"seeds: {message}", file=sys.stderr)
    sys.exit(2)


def load():
    seeds = json.loads(SEEDS.read_text(encoding="utf-8"))
    if not isinstance(seeds, list):
        fail("seeds.json must be a list")
    seen = set()
    for seed in seeds:
        if set(seed) != FIELDS:
            fail(f"seed {seed.get('id')!r} must have exactly the fields {sorted(FIELDS)}")
        if seed["id"] in seen:
            fail(f"duplicate seed id {seed['id']!r}")
        seen.add(seed["id"])
        if seed["expect_layer"] not in LAYERS:
            fail(f"seed {seed['id']!r}: expect_layer must be one of {sorted(LAYERS)}")
        if not all(isinstance(seed[name], str) for name in FIELDS):
            fail(f"seed {seed['id']!r}: every field is a string; use \"\" for no expect_test")
        if seed["find"] == seed["replace"]:
            fail(f"seed {seed['id']!r} changes nothing")
        if not (seed["file"].startswith("Sources/") and ".." not in seed["file"]):
            fail(f"seed {seed['id']!r}: file must be a product file under Sources/")
    return seeds


def occurrences(seed):
    path = ROOT / seed["file"]
    if not path.is_file():
        fail(f"seed {seed['id']!r}: {seed['file']} does not exist")
    return path, path.read_text(encoding="utf-8").count(seed["find"])


def check(seeds):
    stale = []
    for seed in seeds:
        _, count = occurrences(seed)
        if count != 1:
            stale.append(f"{seed['id']}: text occurs {count} times in {seed['file']}, expected exactly once")
    if stale:
        fail("stale seeds (a stale seed is an error, never a skip):\n  " + "\n  ".join(stale))
    print(f"seeds: {len(seeds)} seeds, each matches exactly once")


def find(seeds, identifier):
    for seed in seeds:
        if seed["id"] == identifier:
            return seed
    fail(f"no seed named {identifier!r}")


def apply(seed):
    path, count = occurrences(seed)
    if count != 1:
        fail(f"seed {seed['id']!r} is stale: text occurs {count} times")
    original = path.read_text(encoding="utf-8")
    path.write_text(original.replace(seed["find"], seed["replace"]), encoding="utf-8")
    return path, original


def run(seed):
    if seed["expect_layer"] != "tests":
        fail(f"seed {seed['id']!r} expects the {seed['expect_layer']} layer, which this command does not run")
    command = TEST_COMMAND + (["--filter", seed["expect_test"]] if seed["expect_test"] else WHOLE_LEG)
    RESULTS.mkdir(parents=True, exist_ok=True)
    log = RESULTS / f"{seed['id']}.log"
    path, original = apply(seed)
    try:
        print(f"seeds: applied {seed['id']}; running: {' '.join(command)}", flush=True)
        with log.open("w", encoding="utf-8") as handle:
            process = subprocess.Popen(command, cwd=ROOT, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                status = process.wait(timeout=TIMEOUT_SECONDS)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
                status = None
    finally:
        path.write_text(original, encoding="utf-8")
    text = log.read_text(encoding="utf-8", errors="replace")
    ran = re.search(r"Test run with \d+ tests?", text) is not None
    failed = sorted(set(re.findall(r'✘ Test "?(.+?)"? failed after', text)))
    build_errors = [line.strip() for line in text.splitlines() if re.search(r"\berror: ", line)]
    if status is None:
        # The seeded bug made the run hang. The gate still stops it, at the cost of the time limit.
        outcome = "caught-by-timeout"
    elif ran:
        outcome = "survived" if status == 0 else "caught"
    else:
        # The build refused the seeded code: a check inside the build caught it before any test ran.
        outcome = "caught-at-build" if status != 0 and build_errors else "not-run"
    result = {"id": seed["id"], "construct": seed["construct"], "expect_layer": seed["expect_layer"],
              "outcome": outcome, "failed_test_count": len(failed), "failed_tests": failed[:40],
              "build_errors": [] if ran else build_errors[:10]}
    (RESULTS / f"{seed['id']}.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print("\n".join(text.splitlines()[-15:]))
    print(f"seeds: {seed['id']}: {outcome}; {len(failed)} tests failed")
    for name in failed[:40]:
        print(f"  failed: {name}")
    for line in result["build_errors"]:
        print(f"  build error: {line}")
    sys.exit({"caught": 0, "caught-at-build": 0, "caught-by-timeout": 0, "survived": 1, "not-run": 3}[outcome])


def report(directory):
    results = [json.loads(path.read_text(encoding="utf-8")) for path in sorted(pathlib.Path(directory).rglob("*.json"))]
    expected = {seed["id"] for seed in load() if seed["expect_layer"] == "tests"}
    missing = sorted(expected - {result["id"] for result in results})
    print("| Seed | Construct | Outcome | Tests that failed |")
    print("| --- | --- | --- | ---: |")
    for result in results:
        print(f"| `{result['id']}` | {result['construct']} | {result['outcome']} | {result['failed_test_count']} |")
    for identifier in missing:
        print(f"| `{identifier}` | | no result | |")
    bad = [result["id"] for result in results if result["outcome"] not in ("caught", "caught-at-build", "caught-by-timeout")] + missing
    if bad:
        print(f"\nNot caught: {', '.join(bad)}")
        sys.exit(1)
    print(f"\nAll {len(results)} seeds were caught.")


def main(arguments):
    if not arguments:
        fail(__doc__)
    seeds = load()
    command, rest = arguments[0], arguments[1:]
    if command == "check" and not rest:
        check(seeds)
    elif command == "list":
        if rest == ["--json"]:
            print(json.dumps([seed["id"] for seed in seeds]))
        elif not rest:
            for seed in seeds:
                print(f"{seed['id']}\t{seed['expect_layer']}\t{seed['construct']}")
        else:
            fail(__doc__)
    elif command == "apply" and len(rest) == 1:
        apply(find(seeds, rest[0]))
        print(f"seeds: applied {rest[0]}; do not commit this checkout")
    elif command == "run" and len(rest) == 1:
        run(find(seeds, rest[0]))
    elif command == "report" and len(rest) == 1:
        report(rest[0])
    else:
        fail(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
