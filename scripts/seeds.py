#!/usr/bin/env python3
"""Seeded bugs: deliberate defects that the gate must catch.

A seed is one exact text replacement in one product file. It measures the
checks, not the product: if a seed is applied and the named test still passes,
the checks have a hole.

  seeds.py check                 every seed is well formed and its text occurs exactly once
  seeds.py list [--json [ID...]] seed ids; with IDs, only those, and an unknown one is an error
  seeds.py apply ID              apply one seed to this checkout (use a scratch checkout)
  seeds.py run ID                apply ID, run the tests, and require that they FAIL
  seeds.py report DIR            print a table from the result files in DIR; fail if a seed survived
  seeds.py selftest              check this script's own schema and outcome rules; runs no build

`run` restores the file afterwards and writes .build/seeds/ID.json. Exit status:
0 the seed was caught (tests ran and failed, or the build refused the seeded
code with a compiler error: outcome `caught-at-build`), or the seed cannot run
on this platform (outcome `not-run` with a `reason`; nothing was applied),
1 the seed survived (tests passed with the bug in place) or was caught by the
wrong tests (`caught-by-wrong-tests`), 3 nothing ran and no compiler error was
reported.
A `tests` seed with an `expect_test` runs only that test; one without runs the
whole pull-request test leg, and the result records which tests failed.
An `example-tests` seed is a bug in a demo package. It also names its
`package` directory; its `expect_test` is the `Module/Suite` identifier to
run. On macOS that goes to `xcodebuild -only-testing` through
`scripts/local-validation.sh xcode-test` from that directory; elsewhere it is
`swift test --filter Module.Suite` in that directory, and the result is read
from the xUnit files the run writes. Its `expect_only`, when set, is the one
test (`Module/Suite/test`) that must fail while every other test of the run
passes.
"""
import json
import os
import pathlib
import platform
import re
import signal
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

ROOT = pathlib.Path(__file__).resolve().parent.parent
SEEDS = ROOT / "Verification" / "Seeds" / "seeds.json"
FIELDS = {"id", "construct", "file", "find", "replace", "expect_layer", "expect_test", "why"}
# Fields an `example-tests` seed has in addition.
EXAMPLE_FIELDS = {"package", "expect_only"}
EXAMPLE_LAYER = "example-tests"
LAYERS = {"tests", "differential", "corpus", EXAMPLE_LAYER}
# The layers `run` can run.
RUN_LAYERS = {"tests", EXAMPLE_LAYER}
# The command CI's ordinary test leg runs.
TEST_COMMAND = [
    "swift", "test", "--configuration", "debug",
    "-Xswiftc", "-assert-config", "-Xswiftc", "Debug",
    "-Xswiftc", "-warnings-as-errors", "-j", "3", "--no-parallel",
]
# CI's ordinary test leg (`swift-test-suites`, suite `ordinary`, in ci.yml) holds the filter a seed without an
# `expect_test` runs; `whole_leg` reads it from there.
CI_WORKFLOW = ROOT / ".github" / "workflows" / "ci.yml"
ORDINARY_LEG = re.compile(r"^\s*ordinary\).*?selection=\(--filter '([^']+)'\)", re.M)
RESULTS = ROOT / ".build" / "seeds"
# The pull-request test leg takes about 50 minutes in CI.
TIMEOUT_SECONDS = 90 * 60
# After the time limit the run is asked to stop, so that the local-validation
# wrapper stops the process group of its command, and is killed after this.
STOP_GRACE_SECONDS = 30
CAUGHT = ("caught", "caught-at-build", "caught-by-timeout")


def fail(message):
    print(f"seeds: {message}", file=sys.stderr)
    sys.exit(2)


def whole_leg():
    """The `--filter` of CI's ordinary test leg, read from ci.yml."""
    found = ORDINARY_LEG.findall(CI_WORKFLOW.read_text(encoding="utf-8"))
    if len(found) != 1:
        fail(f"{CI_WORKFLOW.relative_to(ROOT)} must hold exactly one `ordinary) ... selection=(--filter '...')` line")
    return ["--filter", found[0]]


def load():
    return validate(json.loads(SEEDS.read_text(encoding="utf-8")))


def validate(seeds):
    if not isinstance(seeds, list):
        fail("seeds.json must be a list")
    seen = set()
    for seed in seeds:
        if not isinstance(seed, dict):
            fail("every seed must be an object")
        layer = seed.get("expect_layer")
        if not (isinstance(layer, str) and layer in LAYERS):
            fail(f"seed {seed.get('id')!r}: expect_layer must be one of {sorted(LAYERS)}")
        fields = FIELDS | EXAMPLE_FIELDS if layer == EXAMPLE_LAYER else FIELDS
        if set(seed) != fields:
            fail(f"seed {seed.get('id')!r} must have exactly the fields {sorted(fields)}")
        if not all(isinstance(seed[name], str) for name in fields):
            fail(f"seed {seed['id']!r}: every field is a string; use \"\" for no expect_test")
        if seed["id"] in seen:
            fail(f"duplicate seed id {seed['id']!r}")
        seen.add(seed["id"])
        if seed["find"] == seed["replace"]:
            fail(f"seed {seed['id']!r} changes nothing")
        if ".." in seed["file"]:
            fail(f"seed {seed['id']!r}: file must not contain '..'")
        if layer == EXAMPLE_LAYER:
            package = seed["package"]
            if not (package.startswith("Demo/") and ".." not in package and not package.endswith("/")):
                fail(f"seed {seed['id']!r}: package must be a package directory under Demo/")
            if not seed["file"].startswith(package + "/Sources/"):
                fail(f"seed {seed['id']!r}: file must be under {package}/Sources/")
            if not seed["expect_test"] or seed["expect_test"].startswith("-"):
                fail(f"seed {seed['id']!r}: expect_test must be an xcodebuild -only-testing identifier")
            only = seed["expect_only"]
            if only and not (only == seed["expect_test"] or only.startswith(seed["expect_test"] + "/")):
                fail(f"seed {seed['id']!r}: expect_only must be a test inside expect_test")
        elif not seed["file"].startswith("Sources/"):
            fail(f"seed {seed['id']!r}: file must be a product file under Sources/")
    return seeds


def occurrences(seed):
    path = ROOT / seed["file"]
    if not path.is_file():
        fail(f"seed {seed['id']!r}: {seed['file']} does not exist")
    if seed["expect_layer"] == EXAMPLE_LAYER and not (ROOT / seed["package"] / "Package.swift").is_file():
        fail(f"seed {seed['id']!r}: {seed['package']} is not a Swift package directory")
    return path, path.read_text(encoding="utf-8").count(seed["find"])


def check(seeds):
    whole_leg()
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


def xunit_cases(path):
    """Each test case the run wrote to its xUnit files, as (Module/Suite/test, passed or failed).

    `swift test --xunit-output PATH` writes the XCTest results to PATH and the Swift Testing results beside it."""
    cases = []
    for file in (path, path.with_name(path.stem + "-swift-testing.xml")):
        if not file.is_file():
            continue
        for case in ElementTree.parse(file).getroot().iter("testcase"):
            identifier = case.get("classname", "").replace(".", "/", 1) + "/" + case.get("name", "")
            failed = case.find("failure") is not None or case.find("error") is not None
            cases.append((identifier, "failed" if failed else "passed"))
    return cases


def classify(seed, status, text, cases=None):
    """The outcome of a finished run, from its exit status (None: timed out), its log, and, when the run wrote
    xUnit files, the test cases they hold."""
    if cases is not None:
        ran = bool(cases)
        failed = sorted({identifier for identifier, result in cases if result == "failed"})
    elif seed["expect_layer"] == EXAMPLE_LAYER:
        # XCTest, as xcodebuild prints it: Test Case '-[Module.Class testName]' failed (0.1 seconds).
        cases = re.findall(r"Test Case '-\[(\S+)\.(\S+) (\S+)\]' (passed|failed)", text)
        ran = bool(cases)
        failed = sorted({f"{module}/{name}/{test}" for module, name, test, result in cases if result == "failed"})
    else:
        ran = re.search(r"Test run with [1-9]\d* tests?", text) is not None
        failed = sorted(set(re.findall(r'(?:✘|\U00100884) Test "?(.+?)"? failed after', text)))
    build_errors = [line.strip() for line in text.splitlines() if re.search(r"\berror: ", line)]
    if status is None:
        # The seeded bug made the run hang. The gate still stops it, at the cost of the time limit.
        outcome = "caught-by-timeout"
    elif ran:
        outcome = "survived" if status == 0 else "caught"
        if outcome == "caught" and seed.get("expect_only") and failed != [seed["expect_only"]]:
            # Other tests failed too, or the named one did not: the seed does not show what its `why` says.
            outcome = "caught-by-wrong-tests"
    else:
        # The build refused the seeded code: a check inside the build caught it before any test ran.
        outcome = "caught-at-build" if status != 0 and build_errors else "not-run"
    return outcome, failed, [] if ran else build_errors


def write_result(seed, outcome, failed=(), build_errors=(), reason=""):
    result = {"id": seed["id"], "construct": seed["construct"], "expect_layer": seed["expect_layer"],
              "outcome": outcome, "failed_test_count": len(failed), "failed_tests": list(failed[:40]),
              "build_errors": list(build_errors[:10])}
    if reason:
        result["reason"] = reason
    RESULTS.mkdir(parents=True, exist_ok=True)
    (RESULTS / f"{seed['id']}.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    return result


def run(seed):
    if seed["expect_layer"] not in RUN_LAYERS:
        fail(f"seed {seed['id']!r} expects the {seed['expect_layer']} layer, which this command does not run")
    xunit = None
    if seed["expect_layer"] == EXAMPLE_LAYER:
        directory = ROOT / seed["package"]
        if platform.system() == "Darwin":
            # On the owner's Mac a test may run only through the wrapper (AGENTS.md, Host Safety).
            command = [str(ROOT / "scripts" / "local-validation.sh"), "xcode-test", seed["expect_test"]]
        else:
            xunit = RESULTS / f"{seed['id']}.xml"
            command = ["swift", "test", "-j", "3", "--filter", seed["expect_test"].replace("/", ".", 1),
                       "--xunit-output", str(xunit)]
    elif platform.system() == "Darwin":
        if not seed["expect_test"]:
            fail("local product mutations require a focused selector; run unfiltered seeds in CI")
        command = [str(ROOT / "scripts" / "local-validation.sh"), "swiftpm-test", seed["expect_test"], "4"]
        directory = ROOT
    else:
        command = TEST_COMMAND + (["--filter", seed["expect_test"]] if seed["expect_test"] else whole_leg())
        directory = ROOT
    RESULTS.mkdir(parents=True, exist_ok=True)
    if xunit is not None:
        for file in (xunit, xunit.with_name(xunit.stem + "-swift-testing.xml")):
            file.unlink(missing_ok=True)
    log = RESULTS / f"{seed['id']}.log"
    path, original = apply(seed)
    try:
        print(f"seeds: applied {seed['id']}; running in {directory}: {' '.join(command)}", flush=True)
        with log.open("w", encoding="utf-8") as handle:
            process = subprocess.Popen(command, cwd=directory, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                status = process.wait(timeout=TIMEOUT_SECONDS)
            except subprocess.TimeoutExpired:
                status = None
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=STOP_GRACE_SECONDS)
                except subprocess.TimeoutExpired:
                    pass
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait()
    finally:
        path.write_text(original, encoding="utf-8")
    text = log.read_text(encoding="utf-8", errors="replace")
    outcome, failed, build_errors = classify(seed, status, text, xunit_cases(xunit) if xunit is not None else None)
    result = write_result(seed, outcome, failed, build_errors)
    print("\n".join(text.splitlines()[-15:]))
    print(f"seeds: {seed['id']}: {outcome}; {len(failed)} tests failed")
    for name in failed[:40]:
        print(f"  failed: {name}")
    for line in result["build_errors"]:
        print(f"  build error: {line}")
    if outcome == "caught-by-wrong-tests":
        print(f"  expected only: {seed['expect_only']}")
    sys.exit({"caught": 0, "caught-at-build": 0, "caught-by-timeout": 0, "survived": 1,
              "caught-by-wrong-tests": 1, "not-run": 3}[outcome])


def report(directory):
    results = [json.loads(path.read_text(encoding="utf-8")) for path in sorted(pathlib.Path(directory).rglob("*.json"))]
    layers = {seed["id"]: seed["expect_layer"] for seed in load()}
    expected = {identifier for identifier, layer in layers.items() if layer in RUN_LAYERS}
    missing = sorted(expected - {result["id"] for result in results})
    # A seed of an example package cannot run on this platform. It is not caught and it is not a hole.
    skipped = [result for result in results if result["outcome"] == "not-run" and result.get("reason")
               and layers.get(result["id"]) == EXAMPLE_LAYER]
    print("| Seed | Construct | Outcome | Tests that failed |")
    print("| --- | --- | --- | ---: |")
    for result in results:
        outcome = f"not-run: {result['reason']}" if result in skipped else result["outcome"]
        print(f"| `{result['id']}` | {result['construct']} | {outcome} | {result['failed_test_count']} |")
    for identifier in missing:
        print(f"| `{identifier}` | | no result | |")
    bad = [result["id"] for result in results if result["outcome"] not in CAUGHT and result not in skipped] + missing
    if bad:
        print(f"\nNot caught: {', '.join(bad)}")
    if skipped:
        print(f"\nNot run on this platform (run them on macOS): {', '.join(result['id'] for result in skipped)}")
    if bad:
        sys.exit(1)
    print(f"\nAll {len(results) - len(skipped)} seeds that ran were caught.")


def selftest():
    def rejected(seeds):
        try:
            validate(seeds)
        except SystemExit:
            return True
        return False

    plain = {"id": "a", "construct": "c", "file": "Sources/A.swift", "find": "x", "replace": "y",
             "expect_layer": "tests", "expect_test": "", "why": "w"}
    example = dict(plain, id="b", expect_layer=EXAMPLE_LAYER, package="Demo/P", file="Demo/P/Sources/A.swift",
                   expect_test="PTests/Suite", expect_only="PTests/Suite/testPair")
    assert validate([plain, example]) == [plain, example]
    stderr, sys.stderr = sys.stderr, open(os.devnull, "w", encoding="utf-8")
    try:
        assert rejected([dict(plain, expect_layer="unknown")])
        assert rejected([dict(plain, package="Demo/P")]), "a tests seed has no package"
        assert rejected([dict(plain, why=1)])
        assert rejected([plain, plain])
        assert rejected([dict(plain, file="Demo/P/Sources/A.swift")])
        assert rejected([{name: value for name, value in example.items() if name != "expect_only"}])
        assert rejected([dict(example, expect_only=1)])
        assert rejected([dict(example, expect_test="")])
        assert rejected([dict(example, file="Sources/A.swift")])
        assert rejected([dict(example, package="Sources")])
        assert rejected([dict(example, expect_only="PTests/Other/testPair")])
    finally:
        sys.stderr.close()
        sys.stderr = stderr

    def case(test, result):
        return f"Test Case '-[PTests.Suite {test}]' {result} (0.1 seconds).\n"

    pair, alone = case("testPair", "failed"), case("testAlone", "passed")
    assert classify(example, 65, alone + pair) == ("caught", ["PTests/Suite/testPair"], [])
    assert classify(example, 0, alone + case("testPair", "passed")) == ("survived", [], [])
    both = classify(example, 65, case("testAlone", "failed") + pair)
    assert both[0] == "caught-by-wrong-tests" and len(both[1]) == 2
    assert classify(example, 65, case("testAlone", "failed"))[0] == "caught-by-wrong-tests"
    assert classify(dict(example, expect_only=""), 65, case("testAlone", "failed") + pair)[0] == "caught"
    assert classify(example, 65, "A.swift:1:1: error: no member\n") == ("caught-at-build", [], ["A.swift:1:1: error: no member"])
    assert classify(example, 64, "local-validation: timed out waiting for validation lock\n")[0] == "not-run"
    assert classify(example, None, "")[0] == "caught-by-timeout"
    swift = 'Test run with 2 tests in 1 suite failed after 1 seconds with 1 issue.\n✘ Test "pair" failed after 1 seconds with 1 issue.\n'
    assert classify(plain, 1, swift) == ("caught", ["pair"], [])
    assert classify(plain, 1, swift.replace("✘", "\U00100884")) == ("caught", ["pair"], [])
    assert classify(plain, 0, "Test run with 0 tests passed after 0 seconds.")[0] == "not-run"
    assert classify(plain, 0, "Test run with 2 tests in 1 suite passed after 1 seconds.\n") == ("survived", [], [])
    assert classify(plain, 1, "") == ("not-run", [], [])
    linux = [("PTests/Suite/testAlone", "passed"), ("PTests/Suite/testPair", "failed")]
    assert classify(example, 1, "", linux) == ("caught", ["PTests/Suite/testPair"], [])
    assert classify(example, 0, "", [("PTests/Suite/testPair", "passed")]) == ("survived", [], [])
    assert classify(example, 1, "", [("PTests/Suite/testAlone", "failed")])[0] == "caught-by-wrong-tests"
    assert classify(example, 1, "A.swift:1:1: error: no member\n", []) == ("caught-at-build", [], ["A.swift:1:1: error: no member"])
    print("seeds: selftest passed")


def main(arguments):
    if not arguments:
        fail(__doc__)
    if arguments == ["selftest"]:
        return selftest()
    seeds = load()
    command, rest = arguments[0], arguments[1:]
    if command == "check" and not rest:
        check(seeds)
    elif command == "list":
        if rest[:1] == ["--json"]:
            chosen = [find(seeds, identifier) for identifier in rest[1:]] or seeds
            print(json.dumps([seed["id"] for seed in chosen]))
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
