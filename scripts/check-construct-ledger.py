#!/usr/bin/env python3
"""Check the construct ledger and generate its status page.

The ledger (Verification/Ledger/constructs.json) names, for each construct
row, its open/closed state and the Swift tests that guard it. This script:

  (a) validates the ledger schema;
  (b) verifies every referenced test file exists and declares the named suite
      and test (`@Suite("...")` or the type name, `@Test("...")` or
      `func name`);
  (c) verifies every language case source anchor `path#needle` names an
      existing file that contains the needle (a whole word when the needle
      is an identifier, else the exact phrase);
  (d) writes Verification/Ledger/STATUS.md (or checks that it is current
      with --check-status).

Standard library only. Exit status 0 when every check passes, 1 otherwise.

Usage:
  scripts/check-construct-ledger.py                       # (a) + (b) + (c)
  scripts/check-construct-ledger.py --check-status        # + STATUS.md current
  scripts/check-construct-ledger.py --write-status        # regenerate STATUS.md
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass, field

LAYERS = (
    "ledger-tests",
    "differential",
    "corpus",
    "in-compiler-validation",
)
STATES = ("open", "closed", "retired")
DEFAULT_LEDGER = "Verification/Ledger/constructs.json"
DEFAULT_STATUS = "Verification/Ledger/STATUS.md"
GENERATOR_COMMAND = "python3 scripts/check-construct-ledger.py --write-status"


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


@dataclass
class SuiteDecl:
    display: str | None
    tests: list[TestDecl] = field(default_factory=list)

    def find_test(self, name: str) -> TestDecl | None:
        matches = [test for test in self.tests if name in (test.func, test.display, test.signature)]
        return matches[0] if len(matches) == 1 else None


TYPE_DECL = re.compile(
    r"(?<!import )\b(?:struct|class|enum|actor|extension)\s+([A-Za-z_][A-Za-z0-9_.]*)[^{;]*\{"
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
                    suite = suites.setdefault(owner, SuiteDecl(None))
                    suite.tests.append(TestDecl(
                        func=name,
                        display=first_string_argument(text[pos : fm.start()]),
                        signature=function_signature(name, params),
                    ))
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
                        suites.setdefault(name, SuiteDecl(None))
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
# Ledger checks
# --------------------------------------------------------------------------


def string_list(value: object) -> bool:
    return isinstance(value, list) and all(isinstance(item, str) and item for item in value)


def validate_language(language: object, constructs: set[str], errors: list[str]) -> None:
    if not isinstance(language, dict):
        errors.append("language: expected an inventory object")
        return
    for revision in ("entryRevision", "reviewedRevision"):
        if not isinstance(language.get(revision), str) or not re.fullmatch(r"[a-f0-9]{40}", language[revision]):
            errors.append(f"language: {revision} requires a full Git SHA")
    cases = language.get("cases")
    if not isinstance(cases, list) or not cases:
        errors.append("language: cases must be a nonempty list")
        return
    covered = language.get("wholeInventoryConstructs")
    if not string_list(covered):
        errors.append("language: wholeInventoryConstructs must be a list of IDs")
        covered = []
    historical = set(covered)
    known: set[str] = set()
    for case in cases:
        if not isinstance(case, dict) or not isinstance(case.get("id"), str) or not case["id"]:
            errors.append("language: each case requires an ID")
            continue
        identifier = case["id"]
        if identifier in known:
            errors.append(f"language case {identifier}: duplicate ID")
        known.add(identifier)
        for key in ("family", "placement", "entryRule", "remaining"):
            if not isinstance(case.get(key), str) or not case[key].strip():
                errors.append(f"language case {identifier}: missing {key}")
        if case.get("entryDisposition") not in ("supported", "conditional", "rejected", "excluded", "needs decision"):
            errors.append(f"language case {identifier}: invalid entry disposition")
        for key in ("relatedConstructs", "sources", "testLeads"):
            if not string_list(case.get(key)):
                errors.append(f"language case {identifier}: {key} must list strings")
            elif key == "relatedConstructs":
                historical.update(case[key])

    for identifier in sorted(historical - constructs):
        errors.append(f"language: unknown related construct {identifier}")
    for key in ("entryMacros", "observations"):
        records = language.get(key)
        if not isinstance(records, list):
            errors.append(f"language: {key} must be a list")
            continue
        for index, record in enumerate(records):
            label = f"language {key}[{index}]"
            if not isinstance(record, dict) or not string_list(record.get("cases")) or not record["cases"]:
                errors.append(f"{label}: requires at least one case ID")
                continue
            for identifier in sorted(set(record["cases"]) - known):
                errors.append(f"{label}: unknown case {identifier}")
            if key == "entryMacros":
                if not record.get("file") or not record.get("signature") or not isinstance(record.get("line"), int):
                    errors.append(f"{label}: requires an entry file, line and signature")
                continue
            for field, length in (("revision", 40), ("sha256", 64)):
                if not isinstance(record.get(field), str) or not re.fullmatch(rf"[a-f0-9]{{{length}}}", record[field]):
                    errors.append(f"{label}: requires {field}")
            for field in ("artifact", "scope"):
                if not isinstance(record.get(field), str) or not record[field].strip():
                    errors.append(f"{label}: requires {field}")


def validate_schema(ledger: object, errors: list[str]) -> list[dict]:
    if not isinstance(ledger, dict):
        errors.append("ledger: top level must be an object")
        return []
    for key in ("schemaVersion", "constructs"):
        if key not in ledger:
            errors.append(f"ledger: missing top-level key {key!r}")
    for key in sorted(set(ledger) - {"schemaVersion", "description", "constructs", "language"}):
        errors.append(f"ledger: unknown top-level key {key!r}")
    if ledger.get("schemaVersion") != 1:
        errors.append("ledger: schemaVersion must be 1")
    constructs = ledger.get("constructs")
    if not isinstance(constructs, list):
        errors.append("ledger: constructs must be a list")
        return []
    seen: set[str] = set()
    allowed = {"id", "title", "state", "tests", "layers", "open", "note"}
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
        if row.get("state") == "retired":
            reason = row.get("note")
            if not isinstance(reason, str) or not reason.strip():
                errors.append(f"{where}: retired rows require a retirement reason in 'note'")
            if tests or layers:
                errors.append(f"{where}: retired rows cannot claim current evidence")
    if "language" in ledger:
        validate_language(ledger["language"], seen, errors)
    return [r for r in constructs if isinstance(r, dict)]


@dataclass
class RowReport:
    row: dict
    found: int = 0
    problems: list[str] = field(default_factory=list)


def check_source_anchors(root: str, language: object, errors: list[str]) -> None:
    if not isinstance(language, dict) or not isinstance(language.get("cases"), list):
        return
    contents: dict[str, str | None] = {}
    for case in language["cases"]:
        if not isinstance(case, dict) or not string_list(case.get("sources")):
            continue
        for anchor in case["sources"]:
            path, _, needle = anchor.partition("#")
            if path not in contents:
                try:
                    with open(os.path.join(root, path), encoding="utf-8") as handle:
                        contents[path] = handle.read()
                except OSError:
                    contents[path] = None
            text = contents[path]
            where = f"language case {case.get('id')}: source {anchor}"
            if text is None:
                errors.append(f"{where}: file does not exist")
            elif needle and not (re.search(rf"\b{re.escape(needle)}\b", text)
                                 if re.fullmatch(r"\w+", needle) else needle in text):
                errors.append(f"{where}: {needle!r} does not appear in the file")


def check(root: str, ledger_path: str):
    errors: list[str] = []
    warnings: list[str] = []
    with open(os.path.join(root, ledger_path), encoding="utf-8") as handle:
        try:
            ledger = json.load(handle)
        except json.JSONDecodeError as exc:
            return [f"ledger: invalid JSON: {exc}"], [], []
    rows = validate_schema(ledger, errors)
    if isinstance(ledger, dict):
        check_source_anchors(root, ledger.get("language"), errors)

    index = TestIndex(root)
    reports: list[RowReport] = []
    for r in rows:
        rep = RowReport(r)
        reports.append(rep)
        if r.get("state") == "retired":
            continue
        for t in r.get("tests", []):
            if not isinstance(t, dict) or set(t) != {"file", "suite", "test"}:
                continue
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
        if r.get("state") == "closed" and not r.get("tests"):
            warnings.append(f"{r['id']}: closed but names no guarding test")
    return errors, warnings, reports


# --------------------------------------------------------------------------
# Status page
# --------------------------------------------------------------------------


def cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ")


def render_status(reports: list[RowReport], errors: list[str], command: str) -> str:
    total = len(reports)
    mapped = sum(1 for r in reports if r.row.get("tests"))
    closed = [r for r in reports if r.row.get("state") == "closed"]
    retired = [r for r in reports if r.row.get("state") == "retired"]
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
        "Test references are checked against Swift source declarations.",
        "",
        "## Summary",
        "",
        f"- Rows: {total} ({len(closed)} closed, {total - len(closed) - len(retired)} open, {len(retired)} retired)",
        f"- Rows naming at least one test: {mapped}",
        f"- Closed rows naming no guarding test: {len(closed_without)}",
        f"- Problems found by this run: {len(errors)}",
        "",
        "## Closed rows with no guarding test",
        "",
        "These rows are closed, but the ledger names no test that",
        "guards them. Until a test is named, nothing in CI keeps them closed.",
        "",
    ]
    if closed_without:
        for r in closed_without:
            lines.append(f"- `{r.row['id']}` {cell(r.row.get('title', ''))}")
    else:
        lines.append("- none")
    if retired:
        lines += ["", "## Retired rows", "", "These IDs are retained for historical reference.", ""]
        for r in retired:
            lines.append(f"- `{r.row['id']}` {cell(str(r.row.get('note', '')))}")
    lines += [
        "",
        "## All rows",
        "",
        "| id | title | state | tests found/total | layers | open |",
        "|---|---|---|---|---|---|",
    ]
    for r in reports:
        tests_total = len(r.row.get("tests", []))
        problems = "; ".join(r.problems)
        found = f"{r.found}/{tests_total}" + (f" ({problems})" if problems else "")
        lines.append(
            "| {id} | {title} | {state} | {found} | {layers} | {open} |".format(
                id=f"`{r.row.get('id')}`",
                title=cell(r.row.get("title", "")),
                state=r.row.get("state", ""),
                found=cell(found),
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
    parser.add_argument("--write-status", action="store_true", help=f"write {DEFAULT_STATUS}")
    parser.add_argument("--check-status", action="store_true",
                        help=f"fail if {DEFAULT_STATUS} differs from what static mode generates")
    parser.add_argument("--status-output", metavar="FILE", help="write the status page to FILE instead")
    parser.add_argument("--strict", action="store_true",
                        help="treat closed rows without a guarding test as errors")
    args = parser.parse_args(argv)

    errors, warnings, reports = check(args.root, args.ledger)
    if args.strict:
        errors += warnings
        warnings = []

    status = render_status(reports, errors, GENERATOR_COMMAND)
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
