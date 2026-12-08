#!/usr/bin/env python3
"""Stage TLA+ proof modules with their imports and check them with the pinned TLAPS.

`check-language-proof-batch.sh` runs tlapm on `Verification/Semantics/<Module>.tla`
in place, so it can only check top-level modules whose imports are all top-level
siblings. This script covers every other theorem-bearing module:

* modules in subdirectories (`LanguageArgument/`, `AtomicScheduler/` including
  its `*.imports/` folders, `CompilerOutput/`), and
* top-level modules that import a module from a subdirectory or a generated module.

Staging: for module M, the script parses EXTENDS and INSTANCE (comments removed),
follows them transitively through every `.tla` file under `Verification/Semantics`
(module names are unique there; a duplicate fails the run), and copies M plus that
closure into one flat directory `<stage>/<M>/`. Names provided by the TLAPS library
are left to tlapm. tlapm then runs from the repository root on `<stage>/<M>/<M>.tla`,
exactly as the in-place batch runs on `Verification/Semantics/<M>.tla`.

A module whose closure names a module that is neither in the repository nor in the
TLAPS library (for example generated `CompilerInputPageBlock*` byte pages) is
reported `not-attempted` with the missing names: no committed input can stage it.

Pass, as in the in-place batch: exit status 0, `[INFO]: All N obligations proved.`
with N > 0, and no `[ERROR]` line. Importing a theorem does not check its proof;
each module's own proofs are checked only when that module is the tlapm target.

Usage:
  check-staged-proof-modules.py list-in-place --tlapm PATH
  check-staged-proof-modules.py list-staged --tlapm PATH [--group G]
  check-staged-proof-modules.py check --tlapm PATH --group G --evidence DIR
                                [--deadline-epoch S] [--module-timeout S]
Groups: LanguageArgument, rest (everything else that needs staging), all.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

SEMANTICS = Path("Verification/Semantics")
THEOREM = re.compile(r"^[ \t]*(THEOREM|LEMMA|PROPOSITION|COROLLARY)([ \t]|$)", re.M)
THEOREM_COUNT = re.compile(r"^(THEOREM|LEMMA|PROPOSITION|COROLLARY)\b", re.M)
MODULE_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def strip_comments(text):
    # Block comments nest in TLA+; remove innermost first until none remain.
    previous = None
    while previous != text:
        previous = text
        text = re.sub(r"\(\*(?:(?!\(\*|\*\)).)*\*\)", " ", text, flags=re.S)
    return re.sub(r"\\\*[^\n]*", "", text)


def imports_of(path):
    text = strip_comments(path.read_text())
    names = set()
    for match in re.finditer(r"\bEXTENDS\b((?:\s*[A-Za-z_]\w*\s*,)*\s*[A-Za-z_]\w*)", text):
        names.update(name.strip() for name in match.group(1).split(","))
    names.update(re.findall(r"\bINSTANCE\s+([A-Za-z_]\w*)", text))
    return names


def library_modules(tlapm):
    library = Path(tlapm).resolve().parent.parent / "lib" / "tlapm"
    names = {path.stem for path in library.rglob("*.tla")}
    if not {"TLAPS", "Integers", "Sequences"} <= names:
        raise SystemExit(f"TLAPS library not found under {library}")
    return names


class Corpus:
    def __init__(self, library):
        self.library = library
        self.paths = {}
        for path in sorted(SEMANTICS.rglob("*.tla")):
            name = path.stem
            if not MODULE_NAME.match(name):
                raise SystemExit(f"invalid module file name: {path}")
            if name in self.paths:
                raise SystemExit(f"duplicate module name {name}: {self.paths[name]} and {path}")
            if name in library:
                raise SystemExit(f"repository module shadows a TLAPS library module: {path}")
            self.paths[name] = path
        self.imports = {name: imports_of(path) for name, path in self.paths.items()}

    def closure(self, name):
        """Return (repository modules imported transitively, names found nowhere)."""
        seen, missing, stack = set(), set(), [name]
        while stack:
            for child in sorted(self.imports[stack.pop()]):
                if child in self.library:
                    continue
                if child not in self.paths:
                    missing.add(child)
                elif child != name and child not in seen:
                    seen.add(child)
                    stack.append(child)
        return seen, missing

    def has_theorem(self, name):
        return THEOREM.search(self.paths[name].read_text()) is not None

    def top_level(self, name):
        return self.paths[name].parent == SEMANTICS

    def in_place(self, name):
        deps, missing = self.closure(name)
        return self.top_level(name) and not missing and all(self.top_level(d) for d in deps)

    def group(self, name):
        parts = self.paths[name].relative_to(SEMANTICS).parts
        return "LanguageArgument" if parts[0] == "LanguageArgument" else "rest"

    def staged(self, group):
        names = [n for n in self.paths if self.has_theorem(n) and not self.in_place(n)]
        if group != "all":
            names = [n for n in names if self.group(n) == group]
        # Dependencies before their users, so an interface failure shows up first.
        return sorted(names, key=lambda n: (len(self.closure(n)[0]), str(self.paths[n])))


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def obligations(log):
    proved = re.search(r"^\[INFO\]: All ([0-9]+) obligations? proved\.$", log, re.M)
    if proved:
        return int(proved.group(1)), int(proved.group(1))
    failed = re.search(r"^\[ERROR\]: ([0-9]+)/([0-9]+) obligations? failed\.$", log, re.M)
    if failed:
        return int(failed.group(2)) - int(failed.group(1)), int(failed.group(2))
    return None, None


def check(args, corpus):
    tlapm = Path(args.tlapm).resolve()
    evidence = Path(args.evidence)
    if evidence.exists() or evidence.is_symlink():
        raise SystemExit("staged proof evidence already exists")
    (evidence / "logs").mkdir(parents=True)
    stage_root = Path(args.stage or (str(evidence) + "-stage"))
    if stage_root.exists():
        raise SystemExit("stage directory already exists")
    stage_root.mkdir(parents=True)

    version = subprocess.run([str(tlapm), "--version"], capture_output=True, text=True, check=True).stdout
    (evidence / "tlapm-version.txt").write_text(version)
    if not re.fullmatch(r"941f894(-dirty)?\n?", version):
        raise SystemExit("unexpected tlapm version: " + version.strip())
    z3 = tlapm.parent.parent / "lib/tlapm/backends/bin/z3"
    z3_version = subprocess.run([str(z3), "--version"], capture_output=True, text=True, check=True).stdout
    (evidence / "z3-version.txt").write_text(z3_version)
    if z3_version.strip() != "Z3 version 4.15.4 - 64 bit":
        raise SystemExit("unexpected z3 version: " + z3_version.strip())
    (evidence / "source-sha.txt").write_text(
        subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout)
    (evidence / "runner-inputs.sha256").write_text(f"{sha256(__file__)}  scripts/check-staged-proof-modules.py\n")
    (evidence / "proof-sources.sha256").write_text(
        "".join(f"{sha256(p)}  {p}\n" for p in sorted(corpus.paths.values())))

    deadline = args.deadline_epoch or (time.time() + 80 * 60)
    results = []
    for name in corpus.staged(args.group):
        path = corpus.paths[name]
        deps, missing = corpus.closure(name)
        row = {"module": name, "path": str(path), "theorems": len(THEOREM_COUNT.findall(path.read_text())),
               "imports": sorted(str(corpus.paths[d]) for d in deps), "proved": None, "total": None,
               "seconds": 0, "reason": ""}
        results.append(row)
        if missing:
            names = sorted(missing)
            row.update(result="not-attempted", reason=f"needs {len(names)} generated modules not in the repository: "
                       + ", ".join(names[:4]) + (", ..." if len(names) > 4 else ""))
            print(f"{name}\tnot-attempted\t{row['reason']}", flush=True)
            continue
        left = int(deadline - time.time())
        if left < 120:
            row.update(result="not-attempted", reason="job time budget exhausted before this module started")
            print(f"{name}\tnot-attempted\t{row['reason']}", flush=True)
            continue
        stage = stage_root / name
        stage.mkdir()
        for module in [name, *sorted(deps)]:
            shutil.copyfile(corpus.paths[module], stage / (module + ".tla"))
        log_path = evidence / "logs" / (name + ".log")
        limit = min(args.module_timeout, left)
        started = time.time()
        with log_path.open("wb") as log:
            try:
                status = subprocess.run([str(tlapm), "--nofp", str(stage / (name + ".tla"))],
                                        stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                        timeout=limit).returncode
            except subprocess.TimeoutExpired:
                status = None
        row["seconds"] = round(time.time() - started)
        log = log_path.read_text(errors="replace")
        row["proved"], row["total"] = obligations(log)
        passed = (status == 0 and re.search(r"^\[INFO\]: All [1-9][0-9]* obligations? proved\.$", log, re.M)
                  and not re.search(r"^\[ERROR\]", log, re.M))
        if passed:
            row["result"] = "proved"
        elif status is None:
            row.update(result="failed", reason=f"stopped after {limit} s (module time limit)")
        else:
            first_error = next((line for line in log.splitlines() if line.startswith("[ERROR]")), "")
            row.update(result="failed", reason=f"exit {status}; " + (first_error or "no obligation summary"))
        print(f"{name}\t{row['result']}\t{row['proved']}/{row['total']} obligations\t{row['seconds']} s",
              flush=True)
        if row["result"] == "failed":
            lines = log.splitlines()
            start = next((i for i, line in enumerate(lines) if line.startswith("[ERROR]")), max(0, len(lines) - 60))
            print(f"::group::{name} log excerpt")
            print("\n".join(lines[start:start + 80]))
            print("::endgroup::", flush=True)

    with (evidence / "staging.tsv").open("w") as out:
        out.write("module\tstaged imports\n")
        for row in results:
            out.write(row["module"] + "\t" + " ".join(row["imports"]) + "\n")
    with (evidence / "results.tsv").open("w") as out:
        out.write("module\tpath\tresult\tobligations_proved\tobligations_total\tseconds\treason\n")
        for row in results:
            out.write("\t".join(str(row[k]) if row[k] is not None else "-" for k in
                                ["module", "path", "result", "proved", "total", "seconds", "reason"]) + "\n")
    (evidence / "results.json").write_text(json.dumps(results, indent=2) + "\n")

    counts = {k: sum(r["result"] == k for r in results) for k in ["proved", "failed", "not-attempted"]}
    budget = [r for r in results if r["reason"].startswith("job time budget")]
    summary = [f"## Staged proof modules: {args.group}", "",
               f"{counts['proved']} proved, {counts['failed']} failed, {counts['not-attempted']} not attempted "
               f"(of {len(results)} theorem-bearing modules that cannot run in place). "
               "Diagnostic only: a proved module establishes its own theorems from the imported theorem "
               "statements; it does not prove the compiler.", "",
               "| Module | Result | Obligations proved / total | Seconds | Reason |", "| --- | --- | --- | ---: | --- |"]
    for row in results:
        obligations_text = "-" if row["total"] is None else f"{row['proved']} / {row['total']}"
        summary.append(f"| `{row['path']}` | {row['result']} | {obligations_text} | {row['seconds']} | "
                       f"{row['reason'].replace('|', '/')} |")
    text = "\n".join(summary) + "\n"
    (evidence / "summary.md").write_text(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
            out.write(text)
    attempted = counts["proved"] + counts["failed"]
    return 0 if attempted > 0 and counts["failed"] == 0 and not budget else 1


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["list-in-place", "list-staged", "check"])
    parser.add_argument("--tlapm", required=True)
    parser.add_argument("--group", default="all", choices=["LanguageArgument", "rest", "all"])
    parser.add_argument("--evidence")
    parser.add_argument("--stage")
    parser.add_argument("--deadline-epoch", type=int)
    parser.add_argument("--module-timeout", type=int, default=30 * 60)
    args = parser.parse_args()
    if not SEMANTICS.is_dir():
        raise SystemExit("run from the repository root")
    corpus = Corpus(library_modules(args.tlapm))
    if args.mode == "list-in-place":
        for name in sorted(corpus.paths):
            if corpus.in_place(name) and corpus.has_theorem(name):
                print(name)
        return 0
    if args.mode == "list-staged":
        for name in corpus.staged(args.group):
            deps, missing = corpus.closure(name)
            state = "needs-generated:" + ",".join(sorted(missing)) if missing else f"stage-with-{len(deps)}-imports"
            print(f"{corpus.paths[name]}\t{state}")
        return 0
    if not args.evidence or args.group == "all":
        parser.error("check needs --evidence and a single --group")
    return check(args, corpus)


if __name__ == "__main__":
    sys.exit(main())
