#!/usr/bin/env python3
"""Generate, check and self-test the reference-semantics differential corpus.

    python3 -B Tools/ReferenceSemantics/refsem.py generate [--seed S] [--count N]
    python3 -B Tools/ReferenceSemantics/refsem.py check
    python3 -B Tools/ReferenceSemantics/refsem.py selftest
    python3 -B Tools/ReferenceSemantics/refsem.py show NAME

`generate` writes the committed corpus: the Swift models and the reference
results. `check` regenerates both from the seed recorded in corpus.json and
fails unless the committed files match byte for byte. `selftest` runs the
reference unit tests and the generator checks.
"""

import argparse
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from emit_swift import model, models_file, observe_call  # noqa: E402
from generator import MAXIMUM_STATES, generate_program  # noqa: E402
from program import check_program  # noqa: E402
from reference import reference_result  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
CORPUS_JSON = os.path.join(ROOT, "Tests", "Fixtures", "ReferenceSemantics", "corpus.json")
CORPUS_SWIFT = os.path.join(ROOT, "Tests", "Fixtures", "ReferenceSemantics", "GeneratedModels.swift")
FORMAT_VERSION = 1
DEFAULT_SEED = 2026
DEFAULT_COUNT = 25


def build(seed, count):
    programs = []
    models = []
    for index in range(count):
        program, attempt = generate_program(seed, index)
        programs.append(program)
        models.append({
            "name": program["name"],
            "index": index,
            "attempt": attempt,
            "program": program,
            "reference": reference_result(program, MAXIMUM_STATES),
            "swiftSource": model(program),
            "swiftObserve": observe_call(program),
        })
    corpus = {
        "generator": {"formatVersion": FORMAT_VERSION, "seed": seed, "count": count, "maximumStates": MAXIMUM_STATES},
        "models": models,
    }
    text = json.dumps(corpus, indent=1, sort_keys=True) + "\n"
    return text, models_file(programs, seed, count)


def _write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)


def _read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def command_generate(arguments):
    corpus, swift = build(arguments.seed, arguments.count)
    _write(arguments.json, corpus)
    _write(arguments.swift, swift)
    print(summary(json.loads(corpus)))
    return 0


def command_check(arguments):
    committed = json.loads(_read(arguments.json))
    generator = committed["generator"]
    if generator.get("formatVersion") != FORMAT_VERSION:
        print("corpus format %r is not %d" % (generator.get("formatVersion"), FORMAT_VERSION))
        return 1
    corpus, swift = build(generator["seed"], generator["count"])
    ok = True
    for path, expected in ((arguments.json, corpus), (arguments.swift, swift)):
        if _read(path) != expected:
            print("STALE: %s differs from the generator output for seed %d count %d"
                  % (os.path.relpath(path, ROOT), generator["seed"], generator["count"]))
            ok = False
    if ok:
        print("corpus matches generator seed %d count %d" % (generator["seed"], generator["count"]))
    return 0 if ok else 1


def command_selftest(_arguments):
    loader = unittest.TestLoader()
    suite = loader.discover(HERE, pattern="test_*.py", top_level_dir=HERE)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    return 0 if result.wasSuccessful() else 1


def command_show(arguments):
    committed = json.loads(_read(arguments.json))
    for entry in committed["models"]:
        if entry["name"] == arguments.name:
            print(model(entry["program"]))
            print(json.dumps(entry["reference"], indent=1, sort_keys=True))
            return 0
    print("no model named %s" % arguments.name)
    return 1


def summary(corpus):
    models = corpus["models"]

    def count(predicate):
        return sum(1 for entry in models if predicate(entry))

    def has(entry, op):
        return op in json.dumps(entry["program"]["steps"])

    lines = [
        "models: %d" % len(models),
        "with evaluation failures: %d" % count(lambda e: e["reference"]["failures"]),
        "with deadlocks: %d" % count(lambda e: e["reference"]["deadlocks"]),
        "with stuck states that also fail: %d" % count(lambda e: e["reference"]["stuckWithFailure"]),
        "reaching Done (Terminating edge): %d" % count(lambda e: any("| Terminating |" in x for x in e["reference"]["edges"])),
        "with a violated invariant: %d" % count(lambda e: any(not v["holds"] for v in e["reference"]["invariants"].values())),
        "with Either: %d" % count(lambda e: has(e, '"either"')),
        "with Stop: %d" % count(lambda e: has(e, '"stop"')),
        "with Guard: %d" % count(lambda e: has(e, '"guard"')),
        "with an enum field: %d" % count(lambda e: e["program"]["enumCases"]),
        "full states (min/max): %d/%d" % (min(e["reference"]["fullStateCount"] for e in models),
                                          max(e["reference"]["fullStateCount"] for e in models)),
    ]
    return "\n".join(lines)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--json", default=CORPUS_JSON)
    parser.add_argument("--swift", default=CORPUS_SWIFT)
    commands = parser.add_subparsers(dest="command", required=True)
    generate = commands.add_parser("generate")
    generate.add_argument("--seed", type=int, default=DEFAULT_SEED)
    generate.add_argument("--count", type=int, default=DEFAULT_COUNT)
    generate.set_defaults(run=command_generate)
    commands.add_parser("check").set_defaults(run=command_check)
    commands.add_parser("selftest").set_defaults(run=command_selftest)
    show = commands.add_parser("show")
    show.add_argument("name")
    show.set_defaults(run=command_show)
    arguments = parser.parse_args(argv)
    return arguments.run(arguments)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
