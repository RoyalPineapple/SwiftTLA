#!/usr/bin/env python3
"""Check the construct ledger and generate its status page.

The ledger (Verification/Ledger/constructs.json) names, for each construct
row of Verification/Semantics/LanguageProofPlan.md, the Swift tests that guard
it. This script:

  (a) validates the ledger schema and that every plan row appears with the
      same open/closed state as its checkbox in the plan;
  (b) verifies every referenced test file exists and declares the named suite
      and test (`@Suite("...")` or the type name, `@Test("...")` or
      `func name`), and every referenced lemma names a THEOREM in a top-level
      Verification/Semantics/*.tla module (the modules CI's TLAPS job checks);
  (c) given one or more `swift test` console logs (Swift Testing output with
      the ✔/✘/➜ lines) or xUnit XML files via --results, verifies each
      referenced test ran and passed, and fails on any that did not run,
      failed or was skipped;
  (d) writes Verification/Ledger/STATUS.md (or checks that it is current
      with --check-status).

Standard library only. Exit status 0 when every check passes, 1 otherwise.

Usage:
  scripts/check-construct-ledger.py                       # (a) + (b)
  scripts/check-construct-ledger.py --check-status        # + STATUS.md current
  scripts/check-construct-ledger.py --write-status        # regenerate STATUS.md
  scripts/check-construct-ledger.py --results test.log \
      --status-output status-with-results.md              # (c), status elsewhere
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field

LAYERS = (
    "ledger-tests",
    "differential",
    "corpus",
    "in-compiler-validation",
    "lemma",
)
STATES = ("open", "closed")
DEFAULT_LEDGER = "Verification/Ledger/constructs.json"
DEFAULT_PLAN = "Verification/Semantics/LanguageProofPlan.md"
DEFAULT_STATUS = "Verification/Ledger/STATUS.md"
LEMMA_DIR = "Verification/Semantics"
GENERATOR_COMMAND = "python3 scripts/check-construct-ledger.py --write-status"

PLAN_ROW = re.compile(r"^- \[([ xX])\] (\S+) (.*)$")


# --------------------------------------------------------------------------
# Swift source index
# --------------------------------------------------------------------------


def blank_swift(text: str) -> str:
    """Return `text` with comments and string literal contents replaced by
    spaces (newlines kept), so braces and keywords can be found by regex.

    Handles line and nested block comments, single-line strings with escapes
    and interpolation, multi-line (triple-quoted) strings and raw strings
    (#"..."#). Interpolations are blanked as part of the string.
    """
    out = list(text)
    n = len(text)
    i = 0

    def blank(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    while i < n:
        c = text[i]
        if c == "/" and text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            blank(i, j)
            i = j
            continue
        if c == "/" and text.startswith("/*", i):
            depth = 0
            j = i
            while j < n:
                if text.startswith("/*", j):
                    depth += 1
                    j += 2
                elif text.startswith("*/", j):
                    depth -= 1
                    j += 2
                    if depth == 0:
                        break
                else:
                    j += 1
            blank(i, j)
            i = j
            continue
        if c == "#" or c == '"':
            m = re.match(r'(#*)("""|")', text[i:])
            if m and (c == '"' or m.group(1)):
                hashes, quote = m.group(1), m.group(2)
                start = i
                j = i + len(m.group(0))
                close = quote + hashes
                escape = "\\" + hashes
                paren = 0
                while j < n:
                    if text.startswith(escape + "(", j):
                        paren += 1
                        j += len(escape) + 1
                        continue
                    if paren:
                        if text[j] == "(":
                            paren += 1
                        elif text[j] == ")":
                            paren -= 1
                        j += 1
                        continue
                    if text.startswith(escape, j):
                        j += len(escape) + 1
                        continue
                    if text.startswith(close, j):
                        j += len(close)
                        break
                    if quote == '"' and text[j] == "\n":
                        break
                    j += 1
                blank(start, j)
                i = j
                continue
        i += 1
    return "".join(out)


def first_string_argument(attribute: str) -> str | None:
    """Return the first plain string literal argument of `@Test(...)` or
    `@Suite(...)`, unescaped, or None."""
    m = re.match(r'@(?:Test|Suite)\s*\(\s*"((?:[^"\\]|\\.)*)"', attribute, re.S)
    if not m:
        return None
    return re.sub(r"\\(.)", r"\1", m.group(1))


def function_signature(name: str, params: str) -> str:
    """Swift Testing prints an unnamed test as `name(label:label:)`."""
    labels = []
    depth = 0
    current = ""
    for ch in params:
        if ch in "([<":
            depth += 1
        elif ch in ")]>":
            depth -= 1
        if ch == "," and depth == 0:
            labels.append(current)
            current = ""
        else:
            current += ch
    if current.strip():
        labels.append(current)
    result = []
    for p in labels:
        head = p.split(":", 1)[0].strip().split()
        if head:
            result.append(head[0] + ":")
    return f"{name}({''.join(result)})"


@dataclass
class TestDecl:
    func: str
    display: str | None
    signature: str
    line: int


@dataclass
class SuiteDecl:
    type_name: str
    display: str | None
    tests: dict[str, TestDecl] = field(default_factory=dict)

    def find_test(self, name: str) -> TestDecl | None:
        if name in self.tests:
            return self.tests[name]
        for t in self.tests.values():
            if name == t.display or name == t.signature:
                return t
        return None


TYPE_DECL = re.compile(
    r"\b(?:struct|class|enum|actor|extension)\s+([A-Za-z_][A-Za-z0-9_.]*)[^{;]*\{"
)
FUNC_DECL = re.compile(r"\bfunc\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>]*>)?\s*\(")


def index_swift_file(path: str) -> dict[str, SuiteDecl]:
    """Map suite type name -> SuiteDecl for one Swift file.

    A suite is any type (or extension) that directly contains an `@Test`
    function or carries an `@Suite` attribute.
    """
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    blanked = blank_swift(text)
    suites: dict[str, SuiteDecl] = {}
    # Stack of (type name or None, brace depth at which its body opened).
    stack: list[tuple[str | None, int]] = []
    depth = 0
    pending_suite_display: dict[int, str | None] = {}
    events: list[tuple[int, str, re.Match]] = []
    for m in TYPE_DECL.finditer(blanked):
        events.append((m.end() - 1, "type", m))
    for m in re.finditer(r"@Suite\b", blanked):
        events.append((m.start(), "suite", m))
    for m in re.finditer(r"@Test\b", blanked):
        events.append((m.start(), "test", m))
    type_open: dict[int, str] = {m.end() - 1: m.group(1).split(".")[-1] for _, k, m in events if k == "type"}
    attribute_positions = sorted((pos, kind) for pos, kind, _ in events if kind in ("suite", "test"))
    attr_iter = iter(attribute_positions)
    next_attr = next(attr_iter, None)
    last_suite_attr: int | None = None

    def lineno(pos: int) -> int:
        return text.count("\n", 0, pos) + 1

    i = 0
    n = len(blanked)
    while i < n:
        while next_attr is not None and next_attr[0] <= i:
            pos, kind = next_attr
            if kind == "suite":
                last_suite_attr = pos
            else:
                fm = FUNC_DECL.search(blanked, pos)
                if fm:
                    name = fm.group(1)
                    open_paren = fm.end() - 1
                    pdepth, j = 0, open_paren
                    while j < n:
                        if blanked[j] == "(":
                            pdepth += 1
                        elif blanked[j] == ")":
                            pdepth -= 1
                            if pdepth == 0:
                                break
                        j += 1
                    params = blanked[open_paren + 1 : j]
                    owner = next((t for t, _ in reversed(stack) if t), None) or "<top-level>"
                    suite = suites.setdefault(owner, SuiteDecl(owner, None))
                    suite.tests[name] = TestDecl(
                        func=name,
                        display=first_string_argument(text[pos : fm.start()]),
                        signature=function_signature(name, params),
                        line=lineno(fm.start()),
                    )
            next_attr = next(attr_iter, None)
        ch = blanked[i]
        if ch == "{":
            name = type_open.get(i)
            stack.append((name, depth))
            if name:
                display = None
                if last_suite_attr is not None:
                    between = blanked[last_suite_attr:i]
                    if not re.search(r"[{}]", between):
                        display = first_string_argument(text[last_suite_attr:i])
                        suites.setdefault(name, SuiteDecl(name, None))
                    last_suite_attr = None
                if name in suites and display and not suites[name].display:
                    suites[name].display = display
            depth += 1
        elif ch == "}":
            depth -= 1
            if stack:
                stack.pop()
        i += 1
    return suites


class TestIndex:
    def __init__(self, root: str):
        self.root = root
        self._cache: dict[str, dict[str, SuiteDecl] | None] = {}

    def file(self, rel: str) -> dict[str, SuiteDecl] | None:
        if rel not in self._cache:
            path = os.path.join(self.root, rel)
            self._cache[rel] = index_swift_file(path) if os.path.isfile(path) else None
        return self._cache[rel]

    def find_suite(self, rel: str, name: str) -> SuiteDecl | None:
        suites = self.file(rel)
        if not suites:
            return None
        if name in suites:
            return suites[name]
        for s in suites.values():
            if s.display == name:
                return s
        return None


# --------------------------------------------------------------------------
# Test results
# --------------------------------------------------------------------------

LOG_PREFIX = re.compile(r"^(?:\d{4}-\d\d-\d\dT[\d:.]+Z )?")
LOG_SUITE_START = re.compile(r"◇ Suite (\"(?:[^\"\\]|\\.)*\"|\S+) started\.")
LOG_SUITE_END = re.compile(r"(?:✔|✘) Suite (\"(?:[^\"\\]|\\.)*\"|\S+) (?:passed|failed)")
LOG_TEST_START = re.compile(r"◇ Test (\"(?:[^\"\\]|\\.)*\"|\S+) started\.")
# A parameterized test prints `with N test cases` before its verdict.
LOG_TEST_PASS = re.compile(r"✔ Test (\"(?:[^\"\\]|\\.)*\"|\S+) (?:with \d+ test cases? )?passed")
LOG_TEST_FAIL = re.compile(r"✘ Test (\"(?:[^\"\\]|\\.)*\"|\S+) (?:with \d+ test cases? )?failed")
LOG_TEST_SKIP = re.compile(r"➜ Test (\"(?:[^\"\\]|\\.)*\"|\S+) skipped")
LOG_RUN_SUMMARY = re.compile(r"(✔|✘) Test run with (\d+) tests? in (\d+) suites? (passed|failed)")


def _name(token: str) -> str:
    if token.startswith('"'):
        return re.sub(r"\\(.)", r"\1", token[1:-1])
    return token


@dataclass
class Results:
    # (suite name, test name) -> outcome; suite name is the innermost suite
    # that was open when the result was printed ("" when unknown).
    outcomes: dict[tuple[str, str], str] = field(default_factory=dict)
    by_test: dict[str, set[str]] = field(default_factory=dict)
    sources: list[str] = field(default_factory=list)
    summaries: list[str] = field(default_factory=list)

    def record(self, suite: str, test: str, outcome: str) -> None:
        key = (suite, test)
        previous = self.outcomes.get(key)
        # A failure anywhere wins over a pass elsewhere (repeated runs).
        if previous in ("failed",) and outcome != "failed":
            return
        if previous == "passed" and outcome in ("started", "skipped"):
            return
        self.outcomes[key] = outcome
        self.by_test.setdefault(test, set()).add(suite)

    def lookup(self, suite_names: list[str], test_names: list[str]) -> str:
        for s in suite_names:
            for t in test_names:
                if (s, t) in self.outcomes:
                    return self.outcomes[(s, t)]
        return "not run"


def parse_console_log(path: str, results: Results) -> None:
    stack: list[str] = []
    with open(path, encoding="utf-8", errors="replace") as handle:
        for raw in handle:
            line = LOG_PREFIX.sub("", raw.rstrip("\n"))
            if m := LOG_SUITE_START.search(line):
                stack.append(_name(m.group(1)))
            elif m := LOG_SUITE_END.search(line):
                name = _name(m.group(1))
                if name in stack:
                    while stack and stack.pop() != name:
                        pass
            elif m := LOG_TEST_PASS.search(line):
                results.record(stack[-1] if stack else "", _name(m.group(1)), "passed")
            elif m := LOG_TEST_FAIL.search(line):
                results.record(stack[-1] if stack else "", _name(m.group(1)), "failed")
            elif m := LOG_TEST_SKIP.search(line):
                results.record(stack[-1] if stack else "", _name(m.group(1)), "skipped")
            elif (m := LOG_TEST_START.search(line)) and m.group(1) != "run":
                results.record(stack[-1] if stack else "", _name(m.group(1)), "started")
            elif m := LOG_RUN_SUMMARY.search(line):
                results.summaries.append(f"{os.path.basename(path)}: {m.group(0)}")


def parse_xunit(path: str, results: Results) -> None:
    tree = ET.parse(path)
    for case in tree.iter("testcase"):
        classname = case.get("classname", "")
        suite = classname.split(".")[-1]
        name = case.get("name", "")
        if case.find("failure") is not None or case.find("error") is not None:
            outcome = "failed"
        elif case.find("skipped") is not None:
            outcome = "skipped"
        else:
            outcome = "passed"
        results.record(suite, name, outcome)
        # Swift Testing xUnit names unnamed tests `name()`; keep a bare form.
        bare = re.sub(r"\(.*\)$", "", name)
        if bare != name:
            results.record(suite, bare, outcome)


def load_results(paths: list[str]) -> Results:
    results = Results()
    for path in paths:
        with open(path, encoding="utf-8", errors="replace") as handle:
            head = handle.read(512).lstrip()
        if head.startswith("<?xml") or head.startswith("<testsuite"):
            parse_xunit(path, results)
        else:
            parse_console_log(path, results)
        results.sources.append(path)
    return results


# --------------------------------------------------------------------------
# Ledger checks
# --------------------------------------------------------------------------


def read_plan(path: str) -> dict[str, str]:
    rows: dict[str, str] = {}
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            m = PLAN_ROW.match(line.rstrip("\n"))
            if m:
                rows[m.group(2)] = "closed" if m.group(1) in "xX" else "open"
    return rows


def theorem_names(path: str) -> set[str]:
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    return set(re.findall(r"^\s*(?:THEOREM|LEMMA|PROPOSITION|COROLLARY)\s+([A-Za-z0-9_]+)", text, re.M))


def validate_schema(ledger: object, errors: list[str]) -> list[dict]:
    if not isinstance(ledger, dict):
        errors.append("ledger: top level must be an object")
        return []
    for key in ("schemaVersion", "plan", "constructs"):
        if key not in ledger:
            errors.append(f"ledger: missing top-level key {key!r}")
    for key in sorted(set(ledger) - {"schemaVersion", "plan", "description", "constructs"}):
        errors.append(f"ledger: unknown top-level key {key!r}")
    if ledger.get("schemaVersion") != 1:
        errors.append("ledger: schemaVersion must be 1")
    constructs = ledger.get("constructs")
    if not isinstance(constructs, list):
        errors.append("ledger: constructs must be a list")
        return []
    seen: set[str] = set()
    allowed = {"id", "title", "state", "tests", "layers", "open", "lemmas", "note"}
    for index, row in enumerate(constructs):
        where = f"constructs[{index}]"
        if not isinstance(row, dict):
            errors.append(f"{where}: must be an object")
            continue
        rid = row.get("id")
        where = f"{rid or where}"
        for key in sorted(set(row) - allowed):
            errors.append(f"{where}: unknown key {key!r}")
        for key in ("id", "title", "state", "open"):
            if not isinstance(row.get(key), str):
                errors.append(f"{where}: {key!r} must be a string")
        if rid in seen:
            errors.append(f"{where}: duplicate id")
        seen.add(rid)
        if row.get("state") not in STATES:
            errors.append(f"{where}: state must be one of {STATES}")
        tests = row.get("tests")
        if not isinstance(tests, list):
            errors.append(f"{where}: tests must be a list")
            row["tests"] = tests = []
        for t in tests:
            if not (isinstance(t, dict) and set(t) == {"file", "suite", "test"}
                    and all(isinstance(t[k], str) and t[k] for k in t)):
                errors.append(f"{where}: each test must be {{file, suite, test}} strings: {t!r}")
            elif not (t["file"].startswith("Tests/") and t["file"].endswith(".swift")):
                errors.append(f"{where}: test file must be a Tests/**/*.swift path: {t['file']}")
        layers = row.get("layers")
        if not isinstance(layers, list) or any(l not in LAYERS for l in layers):
            errors.append(f"{where}: layers must be a list drawn from {LAYERS}")
            row["layers"] = layers = []
        if len(set(layers)) != len(layers):
            errors.append(f"{where}: duplicate layer")
        # Names match mechanisms: a layer is claimed only with its evidence.
        if ("ledger-tests" in layers) != bool(tests):
            errors.append(f"{where}: 'ledger-tests' layer must be present exactly when tests are listed")
        lemmas = row.get("lemmas", [])
        if not isinstance(lemmas, list) or any(
            not (isinstance(l, dict) and set(l) == {"module", "theorem"}) for l in lemmas
        ):
            errors.append(f"{where}: lemmas must be a list of {{module, theorem}}")
            row["lemmas"] = lemmas = []
        if ("lemma" in layers) != bool(lemmas):
            errors.append(f"{where}: 'lemma' layer must be present exactly when lemmas are listed")
    return [r for r in constructs if isinstance(r, dict)]


@dataclass
class RowReport:
    row: dict
    found: int = 0
    passed: int | None = None
    problems: list[str] = field(default_factory=list)


def check(root: str, ledger_path: str, plan_path: str, result_paths: list[str]):
    errors: list[str] = []
    warnings: list[str] = []
    with open(os.path.join(root, ledger_path), encoding="utf-8") as handle:
        try:
            ledger = json.load(handle)
        except json.JSONDecodeError as exc:
            return [f"ledger: invalid JSON: {exc}"], [], [], None
    rows = validate_schema(ledger, errors)

    plan = read_plan(os.path.join(root, plan_path))
    ids = {r.get("id") for r in rows}
    for pid, state in plan.items():
        if pid not in ids:
            errors.append(f"{pid}: plan row missing from the ledger")
    for r in rows:
        pid = r.get("id")
        if pid not in plan:
            errors.append(f"{pid}: not a checklist row in {plan_path}")
        elif plan[pid] != r.get("state"):
            errors.append(f"{pid}: ledger state {r.get('state')!r} differs from plan checkbox {plan[pid]!r}")

    index = TestIndex(root)
    results = load_results([p for p in result_paths]) if result_paths else None
    reports: list[RowReport] = []
    theorem_cache: dict[str, set[str] | None] = {}
    for r in rows:
        rep = RowReport(r)
        if results is not None:
            rep.passed = 0
        for t in r.get("tests", []):
            if not isinstance(t, dict) or set(t) != {"file", "suite", "test"}:
                continue
            label = f"{t['file']} {t['suite']}/{t['test']}"
            suites = index.file(t["file"])
            if suites is None:
                rep.problems.append(f"missing file: {t['file']}")
                errors.append(f"{r['id']}: test file does not exist: {t['file']}")
                continue
            suite = index.find_suite(t["file"], t["suite"])
            if suite is None:
                rep.problems.append(f"missing suite: {t['suite']}")
                errors.append(f"{r['id']}: suite {t['suite']!r} not declared in {t['file']}")
                continue
            decl = suite.find_test(t["test"])
            if decl is None:
                rep.problems.append(f"missing test: {t['suite']}/{t['test']}")
                errors.append(f"{r['id']}: test {t['test']!r} not declared in {t['file']} suite {t['suite']}")
                continue
            rep.found += 1
            if results is not None:
                suite_names = [suite.type_name] + ([suite.display] if suite.display else [])
                test_names = [n for n in (decl.display, decl.signature, decl.func) if n]
                outcome = results.lookup(suite_names, test_names)
                if outcome == "passed":
                    rep.passed += 1
                else:
                    shown = "did not run" if outcome == "not run" else outcome
                    if outcome == "started":
                        shown = "started but never finished"
                    rep.problems.append(f"{shown}: {t['suite']}/{t['test']}")
                    errors.append(f"{r['id']}: {label} {shown}")
        for lemma in r.get("lemmas", []):
            if not isinstance(lemma, dict) or set(lemma) != {"module", "theorem"}:
                continue
            module = lemma["module"]
            rel = os.path.join(LEMMA_DIR, module + ".tla")
            if module not in theorem_cache:
                path = os.path.join(root, rel)
                theorem_cache[module] = theorem_names(path) if os.path.isfile(path) else None
            names = theorem_cache[module]
            if names is None:
                errors.append(f"{r['id']}: lemma module {rel} does not exist (only top-level modules are CI-checked)")
            elif lemma["theorem"] not in names:
                errors.append(f"{r['id']}: theorem {lemma['theorem']} not declared in {rel}")
        if r.get("state") == "closed" and not r.get("tests"):
            warnings.append(f"{r['id']}: closed in the plan but names no guarding test")
        reports.append(rep)
    return errors, warnings, reports, results


# --------------------------------------------------------------------------
# Status page
# --------------------------------------------------------------------------


def cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ")


def render_status(reports: list[RowReport], results: Results | None, errors: list[str], command: str) -> str:
    total = len(reports)
    mapped = sum(1 for r in reports if r.row.get("tests"))
    closed = [r for r in reports if r.row.get("state") == "closed"]
    closed_without = [r for r in closed if not r.row.get("tests")]
    lines = [
        "# Construct ledger status",
        "",
        f"<!-- GENERATED FILE. Do not edit by hand. Regenerate with: {command} -->",
        "",
        f"This file is generated by `{command}` from",
        "`Verification/Ledger/constructs.json` and the Swift sources in `Tests/`.",
        "Do not edit it by hand.",
        "",
    ]
    if results is None:
        lines += [
            "Static mode: test existence only. No test results were supplied, so the",
            "*passed* column is empty; CI's result check fills it from a `swift test` log.",
            "",
        ]
    else:
        lines += ["Results checked from: " + ", ".join(f"`{os.path.basename(p)}`" for p in results.sources), ""]
        for s in results.summaries:
            lines.append(f"- {s}")
        lines.append("")
    lines += [
        "## Summary",
        "",
        f"- Rows: {total} ({len(closed)} closed, {total - len(closed)} open)",
        f"- Rows naming at least one test: {mapped}",
        f"- Closed rows naming no guarding test: {len(closed_without)}",
        f"- Problems found by this run: {len(errors)}",
        "",
        "## Closed rows with no guarding test",
        "",
        "These rows are checked in the plan, but the ledger names no test that",
        "guards them. Until a test is named, nothing in CI keeps them closed.",
        "",
    ]
    if closed_without:
        for r in closed_without:
            lemmas = ", ".join(f"`{l['module']}.{l['theorem']}`" for l in r.row.get("lemmas", []))
            suffix = f" (CI-checked lemma only: {lemmas})" if lemmas else ""
            lines.append(f"- `{r.row['id']}` {cell(r.row.get('title', ''))}{suffix}")
    else:
        lines.append("- none")
    lines += [
        "",
        "## All rows",
        "",
        "| id | title | state | tests found/total | tests passed | layers | open |",
        "|---|---|---|---|---|---|---|",
    ]
    for r in reports:
        tests_total = len(r.row.get("tests", []))
        passed = "" if r.passed is None else f"{r.passed}/{tests_total}"
        problems = "; ".join(r.problems)
        found = f"{r.found}/{tests_total}" + (f" ({problems})" if problems else "")
        lines.append(
            "| {id} | {title} | {state} | {found} | {passed} | {layers} | {open} |".format(
                id=f"`{r.row.get('id')}`",
                title=cell(r.row.get("title", "")),
                state=r.row.get("state", ""),
                found=cell(found),
                passed=passed,
                layers=", ".join(r.row.get("layers", [])),
                open=cell(r.row.get("open", "")),
            )
        )
    lines.append("")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=".", help="repository root (default: current directory)")
    parser.add_argument("--ledger", default=DEFAULT_LEDGER)
    parser.add_argument("--plan", default=DEFAULT_PLAN)
    parser.add_argument("--results", action="append", default=[], metavar="FILE",
                        help="swift test console log or xUnit XML; repeatable (check c)")
    parser.add_argument("--write-status", action="store_true", help=f"write {DEFAULT_STATUS}")
    parser.add_argument("--check-status", action="store_true",
                        help=f"fail if {DEFAULT_STATUS} differs from what static mode generates")
    parser.add_argument("--status-output", metavar="FILE", help="write the status page to FILE instead")
    parser.add_argument("--strict", action="store_true",
                        help="treat closed rows without a guarding test as errors")
    args = parser.parse_args(argv)
    if args.results and (args.write_status or args.check_status):
        parser.error("--write-status/--check-status describe the static page; use --status-output with --results")

    errors, warnings, reports, results = check(args.root, args.ledger, args.plan, args.results)
    if args.strict:
        errors += warnings
        warnings = []

    status = render_status(reports, results, errors, GENERATOR_COMMAND)
    status_path = os.path.join(args.root, DEFAULT_STATUS)
    if args.write_status:
        with open(status_path, "w", encoding="utf-8") as handle:
            handle.write(status)
    if args.status_output:
        with open(args.status_output, "w", encoding="utf-8") as handle:
            handle.write(status)
    if args.check_status:
        try:
            with open(status_path, encoding="utf-8") as handle:
                current = handle.read()
        except FileNotFoundError:
            current = None
        if current != status:
            errors.append(f"{DEFAULT_STATUS} is stale; regenerate with: {GENERATOR_COMMAND}")

    total = len(reports)
    mapped = sum(1 for r in reports if r.row.get("tests"))
    refs = sum(len(r.row.get("tests", [])) for r in reports)
    found = sum(r.found for r in reports)
    print(f"construct ledger: {total} rows, {mapped} naming tests, {found}/{refs} test references found")
    if results is not None:
        passed = sum(r.passed or 0 for r in reports)
        print(f"results: {passed}/{refs} referenced tests passed in {', '.join(results.sources)}")
        for s in results.summaries:
            print(f"  {s}")
    for w in warnings:
        print(f"warning: {w}")
    for e in errors:
        print(f"error: {e}")
    if errors:
        print(f"FAILED with {len(errors)} error(s)")
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
