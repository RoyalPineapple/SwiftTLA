#!/usr/bin/env python3
"""List the checklist rows of LanguageProofPlan.md and the tests they cite.

Prints JSON: one object per `- [x]` / `- [ ]` row with its id, state, title
line, paragraph text, and the test-like names the paragraph cites:

  suites     backticked names ending in `Tests` (or `Tests.name`)
  tests      backticked `Suite.member` names and backticked identifiers that
             equal a test function name or display name in Tests/
  files      backticked `*.swift` file names
  commits    backticked 8-hex-digit commit abbreviations
  receipts   backticked `.git/swifttla-proof-evidence/...` paths
  theorems   backticked identifiers declared as THEOREM/LEMMA in a top-level
             Verification/Semantics/*.tla module

Each cited suite/test is resolved against the Swift sources in Tests/ and
reported with the file that declares it, or as unresolved. These are
heuristics for seeding Verification/Ledger/constructs.json; they are not the
ledger. Standard library only.

Usage: python3 Verification/Ledger/extract_plan_rows.py [--root .] [--summary]
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import sys

ROW = re.compile(r"^- \[([ xX])\] (\S+) (.*)$")
TICK = re.compile(r"`([^`]+)`")


def load_checker(root: str):
    sys.dont_write_bytecode = True
    path = os.path.join(root, "scripts", "check-construct-ledger.py")
    spec = importlib.util.spec_from_file_location("check_construct_ledger", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def read_rows(plan: str) -> list[dict]:
    """Rows with their paragraph, plus `section_text`: the non-row prose of
    the `##`/`###` section the row sits in (for example a section-level
    "Regression owners:" line)."""
    rows: list[dict] = []
    current: dict | None = None
    section: list[str] = []
    section_rows: list[dict] = []
    with open(plan, encoding="utf-8") as handle:
        for line in handle:
            line = line.rstrip("\n")
            if line.startswith("#"):
                section, section_rows, current = [], [], None
                continue
            m = ROW.match(line)
            if m:
                current = {
                    "id": m.group(2),
                    "state": "closed" if m.group(1) in "xX" else "open",
                    "title": m.group(3).strip(),
                    "paragraph": [],
                    "section_text": section,
                }
                rows.append(current)
                section_rows.append(current)
            elif current is not None and line.startswith("  ") and line.strip():
                current["paragraph"].append(line.strip())
            else:
                current = None
                if line.strip():
                    section.append(line.strip())
    return rows


def index_tests(root: str, checker) -> tuple[dict, dict]:
    """Return (suite name -> [file], test name -> [(file, suite, func)])."""
    suites: dict[str, list[str]] = {}
    tests: dict[str, list[tuple[str, str, str]]] = {}
    for directory, dirs, files in os.walk(os.path.join(root, "Tests")):
        dirs[:] = [d for d in dirs if d != ".build"]
        for name in files:
            if not name.endswith(".swift"):
                continue
            path = os.path.join(directory, name)
            rel = os.path.relpath(path, root)
            for suite in checker.index_swift_file(path).values():
                for key in {suite.type_name, suite.display} - {None}:
                    suites.setdefault(key, []).append(rel)
                for t in suite.tests.values():
                    for key in {t.func, t.display, t.signature} - {None}:
                        tests.setdefault(key, []).append((rel, suite.type_name, t.func))
    return suites, tests


def top_level_theorems(root: str) -> set[str]:
    names: set[str] = set()
    folder = os.path.join(root, "Verification", "Semantics")
    for name in os.listdir(folder):
        if name.endswith(".tla"):
            with open(os.path.join(folder, name), encoding="utf-8") as handle:
                names.update(re.findall(r"^\s*(?:THEOREM|LEMMA)\s+([A-Za-z0-9_]+)", handle.read(), re.M))
    return names


def extract(root: str) -> list[dict]:
    checker = load_checker(root)
    rows = read_rows(os.path.join(root, "Verification", "Semantics", "LanguageProofPlan.md"))
    suites, tests = index_tests(root, checker)
    theorems = top_level_theorems(root)
    for row in rows:
        text = " ".join([row["title"]] + row["paragraph"])
        ticks = TICK.findall(text)
        cited_suites, cited_tests, files, commits, receipts, thms = [], [], [], [], [], []
        for tick in ticks:
            if tick.endswith(".swift"):
                files.append(tick)
            elif re.fullmatch(r"[0-9a-f]{8}", tick):
                commits.append(tick)
            elif tick.startswith(".git/swifttla-proof-evidence/"):
                receipts.append(tick)
            elif re.fullmatch(r"[A-Za-z_]\w*Tests(\.\w+)?", tick):
                suite, _, member = tick.partition(".")
                cited_suites.append({"name": suite, "files": suites.get(suite, [])})
                if member:
                    hits = [h for h in tests.get(member, []) if h[1] == suite]
                    cited_tests.append({"name": tick, "resolved": hits})
            elif tick in tests and re.fullmatch(r"[A-Za-z_]\w*", tick) and len(tick) > 12:
                cited_tests.append({"name": tick, "resolved": tests[tick]})
            if tick in theorems:
                thms.append(tick)
        section_suites = sorted({t for t in TICK.findall(" ".join(row.pop("section_text")))
                                 if re.fullmatch(r"[A-Za-z_]\w*Tests", t)})
        row["paragraph"] = " ".join(row["paragraph"])
        row["cites"] = {
            "suites": cited_suites,
            "tests": cited_tests,
            "files": files,
            "commits": list(dict.fromkeys(commits)),
            "receipts": list(dict.fromkeys(receipts)),
            "theorems": list(dict.fromkeys(thms)),
            "section_suites": [{"name": n, "files": suites.get(n, [])} for n in section_suites],
        }
    return rows


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=".")
    parser.add_argument("--summary", action="store_true", help="print one line per row instead of JSON")
    args = parser.parse_args(argv)
    rows = extract(args.root)
    if args.summary:
        for row in rows:
            c = row["cites"]
            print(
                f"{row['id']:8} {row['state']:6} suites={len(c['suites'])} tests={len(c['tests'])} "
                f"files={len(c['files'])} commits={len(c['commits'])} receipts={len(c['receipts'])} "
                f"theorems={len(c['theorems'])} section_suites={len(c['section_suites'])}  {row['title'][:60]}"
            )
        closed = sum(r["state"] == "closed" for r in rows)
        citing = sum(bool(r["cites"]["suites"] or r["cites"]["tests"]) for r in rows)
        section = sum(bool(r["cites"]["section_suites"]) for r in rows)
        print(f"rows={len(rows)} closed={closed} open={len(rows) - closed} citing-a-test={citing} "
              f"in-a-section-naming-suites={section}")
    else:
        json.dump(rows, sys.stdout, indent=1)
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
