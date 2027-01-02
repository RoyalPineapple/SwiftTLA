#!/usr/bin/env python3
"""Writes the TLC check of one port against its original, for a port with the original's names and shapes.

usage: scripts/write-against-original.py <case-id> <export-directory>

<export-directory> holds the port's export for the case, as `tlc-validate oracle export` writes it. The script writes
Examples/Verification/AgainstOriginal/<case-id>/ with two modules and their configurations:

  PortRefinesOriginal  runs the port, checks the original's spec (or Init and Next), claims and steps agree
  OriginalRefinesPort  runs the original with its own constants, checks the port's spec, claims and steps agree

The files are meant to be read and checked in. This script only saves typing: TLC is the judge, and a mistake here
shows up as a check TLC refuses or a check a reader can see is missing. Where the port keeps a value in another shape
the script stops and names the variables; write those two modules by hand with a map (see spanning or
disruptor-spmc).
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CASES = ROOT / "Verification/FiniteGraph/cases.json"
FIXTURES = ROOT / "Verification/FiniteGraph/fixtures"
KEYWORDS = ("SPECIFICATION", "INIT", "NEXT", "CONSTANT", "CONSTANTS", "CONSTRAINT", "CONSTRAINTS", "ACTION_CONSTRAINT",
            "ACTION_CONSTRAINTS", "INVARIANT", "INVARIANTS", "PROPERTY", "PROPERTIES", "SYMMETRY", "VIEW", "ALIAS",
            "POSTCONDITION", "CHECK_DEADLOCK")


def sections(cfg: str) -> list[tuple[str, str]]:
    """The configuration's sections in order, as (keyword, body)."""
    text = re.sub(r"\\\*.*", "", re.sub(r"\(\*.*?\*\)", "", cfg, flags=re.S))
    pattern = re.compile(r"^\s*(" + "|".join(KEYWORDS) + r")\b", re.M)
    found = list(pattern.finditer(text))
    return [(m.group(1), text[m.end():(found[i + 1].start() if i + 1 < len(found) else len(text))].strip())
            for i, m in enumerate(found)]


def operators(tla: str) -> dict[str, int]:
    """Top-level definitions and their number of parameters."""
    result = {}
    for m in re.finditer(r"^([A-Za-z_][A-Za-z0-9_]*)\s*(\(([^)]*)\))?\s*==", tla, re.M):
        result[m.group(1)] = len([p for p in (m.group(3) or "").split(",") if p.strip()])
    return result


def variables(tla: str) -> set[str]:
    """Every name in a VARIABLE or VARIABLES declaration, which runs until the next definition or keyword."""
    text = re.sub(r"\(\*.*?\*\)|\\\*[^\n]*", "", tla, flags=re.S)
    names = set()
    for m in re.finditer(r"^\s*VARIABLES?\b(.*?)(?=^\S.*==|^\s*(?:CONSTANTS?|ASSUME|VARIABLES?|INSTANCE|LOCAL|-{4,}|={4,})\b)",
                         text, re.M | re.S):
        names |= set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", m.group(1)))
    return names


def constants(tla: str) -> set[str]:
    """Every name in a CONSTANT or CONSTANTS declaration, which runs until a blank line, the next definition or keyword."""
    # A line that holds only a comment is dropped whole, so it doesn't read as the blank line that ends a declaration.
    text = re.sub(r"^[ \t]*\\\*[^\n]*\n", "", tla, flags=re.M)
    text = re.sub(r"\(\*.*?\*\)|\\\*[^\n]*", "", text, flags=re.S)
    names = set()
    for m in re.finditer(r"^\s*CONSTANTS?\b(.*?)(?=^\s*$|^\S.*==|^\s*(?:CONSTANTS?|ASSUME|VARIABLES?|INSTANCE|LOCAL|-{4,}|={4,})\b)",
                         text, re.M | re.S):
        names |= set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*(?=\s*(?:,|$|\())", m.group(1), re.M))
    return names


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 64
    case_id, export = sys.argv[1], pathlib.Path(sys.argv[2])
    entry = next(c for c in json.loads(CASES.read_text())["cases"] if c["id"] == case_id)
    # The names in the root module's scope: its own, and those of the modules it extends or instantiates unnamed.
    # A module instantiated under a name (`A == INSTANCE Alternate`) keeps its variables to itself.
    available = {p.stem: p for p in [FIXTURES / entry["module"]] + [FIXTURES / i for i in entry["imports"]]}
    pending, seen = [pathlib.Path(entry["module"]).stem], []
    while pending:
        name = pending.pop()
        if name in seen or name not in available:
            continue
        seen.append(name)
        text = available[name].read_text()
        for m in re.finditer(r"^\s*EXTENDS\s+([\w\s,]+)$", text, re.M):
            pending += re.findall(r"\w+", m.group(1))
        pending += re.findall(r"^\s*(?:LOCAL\s+)?INSTANCE\s+(\w+)", text, re.M)
    original_text = "\n".join(available[n].read_text() for n in seen)
    original_root = pathlib.Path(entry["module"]).stem
    original_cfg = sections((FIXTURES / entry["configuration"]).read_text())
    port_tla = next(export.glob("*.tla"))
    port_text = port_tla.read_text()
    port_cfg = sections(port_tla.with_suffix(".cfg").read_text())

    port_vars, original_vars = variables(port_text), variables(original_text)
    if port_vars != original_vars:
        print(f"{case_id}: the port and the original keep different variables; write the two modules by hand with a map.\n"
              f"  only in the port: {sorted(port_vars - original_vars)}\n"
              f"  only in the original: {sorted(original_vars - port_vars)}", file=sys.stderr)
        return 1
    port_ops, original_ops = operators(port_text), operators(original_text)
    # Steps are compared over the variables themselves: an export with one variable defines no `vars`.
    subscript = "<<" + ", ".join(sorted(port_vars)) + ">>"
    # A model value the port declares as a constant, where the original only names it in its configuration.
    extra = sorted(constants(port_text) - constants(original_text))

    # The original's behaviour: its SPECIFICATION, or INIT and NEXT with no fairness.
    spec = dict((k, v.split()[0]) for k, v in original_cfg if k in ("SPECIFICATION", "INIT", "NEXT"))
    if "SPECIFICATION" in spec:
        original_spec = f"O!{spec['SPECIFICATION']}"
        original_side = f"{spec['SPECIFICATION']}"
    else:
        original_spec = f"O!{spec['INIT']} /\\ [][O!{spec['NEXT']}]_{subscript}"
        original_side = f"{spec['INIT']} /\\ [][{spec['NEXT']}]_{subscript}"
    # The original's next-state relation: its NEXT, or the action its SPECIFICATION boxes.
    original_next = spec.get("NEXT")
    if original_next is None:
        boxed = re.search(rf"^{re.escape(spec['SPECIFICATION'])}\s*==.*?\[\]\[\s*(\w+)\s*\]_", original_text, re.M | re.S)
        original_next = boxed.group(1) if boxed else "Next"
    port_claims = [n for k, v in port_cfg if k in ("INVARIANT", "INVARIANTS") for n in v.split()
                   if not n.endswith("_defined") and n in original_ops and original_ops[n] == 0 and n != "TypeOK2"]
    # A step with a parameter is compared for each value the port's Next quantifies it over.
    domains = dict(re.findall(r"\\E\s+\w+\s+\\in\s+([^:]+?)\s*:\s*(\w+)\(\w+\)", port_text))
    domains = {action: domain for domain, action in domains.items()}
    # The port's steps are the operators its Next names; each is compared where the original has one of that name.
    body = re.search(r"^Next\s*==(.*?)(?=^\S)", port_text, re.M | re.S)
    named = set(re.findall(r"\b(\w+)\b", body.group(1))) if body else set()
    shared = [a for a in sorted(named) if a in port_ops and a in original_ops and port_ops[a] == original_ops[a]
              and a not in ("Init", "Next", "Spec", "vars", "Terminating")]

    def step_agreement(port_prefix: str, original_prefix: str) -> str:
        lines = []
        for action in shared:
            arity = port_ops[action]
            if arity == 0:
                lines.append(f"({port_prefix}{action} <=> {original_prefix}{action})")
            elif arity == 1 and action in domains:
                # The domain is written in the port's names; a name only the port defines is read through P.
                domain = domains[action]
                if port_prefix == "P!" and re.fullmatch(r"\w+", domain) and domain in port_ops and domain not in original_ops:
                    domain = "P!" + domain
                elif port_prefix == "P!" and not (re.fullmatch(r"\w+", domain) and domain in set(original_ops) | constants(original_text)):
                    continue
                lines.append(f"(\\A p \\in {domain} : {port_prefix}{action}(p) <=> {original_prefix}{action}(p))")
        return " /\\ ".join(lines)

    folder = ROOT / "Examples/Verification/AgainstOriginal" / case_id
    folder.mkdir(parents=True, exist_ok=True)
    port_steps, original_steps = step_agreement("", "O!"), step_agreement("P!", "")
    # Both runs print, by name, every constant the original's configuration gives a value; the runner fails unless the
    # two prints agree and name each of those constants, so the two runs check the same sizes. A constant the
    # configuration replaces with an operator that takes parameters (`Seq <- BoundedSeq`) can't be printed: the port's
    # run gets the same replacement, through the original's operator.
    bound = [(m.group(1), m.group(2), m.group(3)) for k, v in original_cfg if k in ("CONSTANT", "CONSTANTS")
             for m in re.finditer(r"(\w+)\s*(=|<-)\s*(?:\[\w+\]\s*)?([^\s]+)", v)]
    replaced = [(name, target) for name, how, target in bound if how == "<-" and original_ops.get(target, 0) > 0]
    printed = sorted({name for name, _, _ in bound} - set(dict(replaced)))
    record = "[" + ", ".join(f"{n} |-> {n}" for n in printed) + "]" if printed else "<<>>"
    sizes = f"ASSUME PrintT(<<\"SameConstants\", {record}>>) /\\ PrintT(\"SameConstantsEnd\")"
    through = "".join(f"{t}({', '.join(f'a{i}' for i in range(original_ops[t]))}) == O!{t}({', '.join(f'a{i}' for i in range(original_ops[t]))})\n"
                      for _, t in replaced)
    claims_p = " /\\ ".join(f"({c} <=> O!{c})" for c in port_claims) or "TRUE"
    claims_o = " /\\ ".join(f"(P!{c} <=> {c})" for c in port_claims) or "TRUE"
    (folder / "PortRefinesOriginal.tla").write_text(f"""---- MODULE PortRefinesOriginal ----
\\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE {original_root}
{sizes}
{through}OriginalSpec == {original_spec}
SameEnabled == (ENABLED Next) <=> (ENABLED O!{original_next})
SameClaims == {claims_p}
{f"SameActions == [][{port_steps}]_{subscript}" if port_steps else ""}
====
""")
    (folder / "OriginalRefinesPort.tla").write_text(f"""---- MODULE OriginalRefinesPort ----
\\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS {original_root}, TLC
{("CONSTANTS " + ", ".join(extra)) if extra else ""}
P == INSTANCE Port
{sizes}
OriginalSpec == {original_side}
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED {original_next})
SameClaims == {claims_o}
{f"SameActions == [][{original_steps}]_{subscript}" if original_steps else ""}
====
""")
    actions = " SameActions" if port_steps else ""
    deadlock = [f"CHECK_DEADLOCK {v}" for k, v in original_cfg if k == "CHECK_DEADLOCK"]
    (folder / "PortRefinesOriginal.cfg").write_text("\n".join(
        [f"CONSTANT {n} <- {t}" for n, t in replaced] + [f"PROPERTY OriginalSpec{actions}", "INVARIANT SameEnabled SameClaims"] + deadlock) + "\n")
    kept = [f"{k}\n    {v}" for k, v in original_cfg if k in ("CONSTANT", "CONSTANTS", "CONSTRAINT", "CONSTRAINTS", "CHECK_DEADLOCK")]
    port_values = [f"CONSTANT {b.strip()}" for k, v in port_cfg if k in ("CONSTANT", "CONSTANTS")
                   for b in v.splitlines() if b.strip() and b.split("=")[0].strip() in extra]
    (folder / "OriginalRefinesPort.cfg").write_text("\n".join(
        kept + port_values + ["SPECIFICATION OriginalSpec", f"PROPERTY PortSpec{actions}", "INVARIANT SameEnabled SameClaims"]) + "\n")
    print(f"{case_id}: wrote {folder.relative_to(ROOT)}; {len(shared)} steps and {len(port_claims)} claims compared by name")
    return 0


if __name__ == "__main__":
    sys.exit(main())
