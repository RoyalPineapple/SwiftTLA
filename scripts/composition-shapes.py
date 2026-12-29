#!/usr/bin/env python3
"""Writes one small model per way of composing models, for the composition shapes test.

A shape is a holder (top, or wrapped in an owned or a linked model) x how it holds the member
(@Owned or @Linked) x one member or copies x the member: with or without a process, holding
nothing, an owned Bell or a linked Bell, and a held link to Svc it sends to or (from its process)
awaits. AW shapes: a parent process awaits an action of a linked member. 195 shapes.

Every shape is plain Swift a developer could write, so every shape must either work, or be listed in
Tests/CompositionShapeTests/shapes.json under a known gap. The test fails when a shape changes in
either direction, so a fix updates the list.

Usage: scripts/composition-shapes.py   (rewrites Tests/CompositionShapeTests/Shapes)
"""
import json, os, shutil, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Tests", "CompositionShapeTests")

def member_variants():
    for p in "NP":
        for i in "NOL":
            for k in ("NSA" if p == "P" else "NS"):
                yield p, i, k

def mname(p, i, k): return f"M_{p}{i}{k}"

def member_src(p, i, k, q=False):
    n = mname(p, i, k) + ("_Q" if q else "")
    L = []
    L.append("import SwiftTLA\nimport SwiftTLAMacros\n")
    L.append(f"// process={'yes' if p=='P' else 'no'} inner={dict(N='none',O='owned Bell',L='linked Bell')[i]} "
             f"heldLink={dict(N='none',S='send to Svc',A='await Svc from process')[k]}")
    L.append(("@Fair " if p == "P" else "") + "@TLAModel")
    L.append(f"struct {n} {{")
    L.append("    @Outputs enum Output: Hashable, Sendable { case done }")
    L.append("    private(set) var rung = false")
    if q: L.append("    private(set) var asked = false")
    if i != "N": L.append("    private(set) var innerHeard = false")
    if k == "A": L.append("    private(set) var reply = false")
    if i == "O": L.append("    @Owned private(set) var inner = Bell()")
    if i == "L": L.append("    @Linked var inner = Bell()")
    if k != "N": L.append("    @Linked var svc: Svc")
    throws = " throws" if (i == "L" or k == "S") else ""
    # The waiting parent's second request acknowledges the actual ring.
    confirming = q and p == "P"
    result = " -> Bool" if confirming else ""
    L.append(f"    @Action mutating func ring(){throws}{result} {{")
    if i == "O": L.append("        inner.ring()")
    if i == "L": L.append("        try $inner.send(.ring)")
    if k == "S": L.append("        try $svc.send(.ping)")
    L.append("        rung = true")
    if confirming: L.append("        return rung")
    if p == "N" and i == "N": L.append("        outputs.done()")
    L.append("    }")
    if q: L.append("    @Action mutating func ask() -> Bool {\n        asked = true\n        return true\n    }")
    if i != "N":
        key = "\\Self.inner" if i == "O" else "\\Self.$inner"
        L.append(f"    @Outputs(of: {key})")
        L.append("    private mutating func innerSaid(_ output: Bell.Output) {")
        L.append("        switch output {")
        L.append("        case .rang:")
        L.append("            innerHeard = true")
        if p == "N": L.append("            outputs.done()")
        L.append("        }\n    }")
    if p == "P":
        L.append("    @Process private static func run() async throws {")
        if k == "A":
            L.append("        let answer = try await svc.ask()")
            L.append("        try await finish(answer)")
        else:
            L.append("        try await finish()")
        L.append("    }")
        arg = "_ answer: Bool" if k == "A" else ""
        cond = "rung" + (" && innerHeard" if i != "N" else "")
        L.append(f"    @Step private mutating func finish({arg}) throws {{")
        L.append(f"        try #when({cond})")
        if k == "A": L.append("        reply = answer")
        L.append("        outputs.done()")
        L.append("    }")
    L.append("}")
    return "\n".join(L) + "\n"

COMMON = '''import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Bell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rang = false
    @Action mutating func ring() {
        rang = true
        outputs.rang()
    }
}

@TLAModel
struct Svc {
    @Outputs enum Output: Hashable, Sendable { case pong }
    private(set) var pinged = false
    private(set) var asked = false
    @Action mutating func ping() {
        pinged = true
        outputs.pong()
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}
'''

def parent_src(name, mark, count, p, i, k, twin):
    M = mname(p, i, k)
    init = f"{M}(svc: \\Self.$svc)" if k != "N" else f"{M}()"
    L = ["@TLAModel", f"struct {name} {{", "    @Outputs enum Output: Hashable, Sendable { case heard }"]
    if k != "N": L.append("    @Linked var svc = Svc()")
    if count == "1":
        if mark == "O": L.append(f"    @Owned private(set) var m = {init}")
        else: L.append(f"    @Linked var m = {init}")
        L.append("    private(set) var sent = false")
        L.append("    private(set) var heard = false")
    else:
        if mark == "O": L.append(f"    @Owned private(set) var ms: [MemberID<{M}>: {M}] = [:]")
        else: L.append(f"    @Linked var ms: [MemberID<{M}>: {M}] = [:]")
        L.append(f"    private(set) var heard: Set<MemberID<{M}>> = []")
    if k == "S": L.append("    private(set) var ponged = false")
    mthrows = (i == "L" or k == "S")
    if count == "1":
        L.append("    @Fair @Action mutating func ring() throws {")
        L.append("        try #when(!sent)")
        if mark == "O": L.append(f"        {'try ' if mthrows else ''}m.ring()")
        else: L.append("        try $m.send(.ring)")
        L.append("        sent = true")
        L.append("    }")
    else:
        L.append(f"    @Fair @Action mutating func add(_ id: MemberID<{M}>) throws {{")
        if mark == "O":
            L.append("        try #when(ms[id] == nil)")
            L.append(f"        ms[id] = {init}")
            L.append(f"        {'try ' if mthrows else ''}ms[id]?.ring()")
        else:
            L.append("        try #when($ms[id] == nil)")
            L.append(f"        $ms.insert({init}, forKey: id)")
            L.append("        try $ms[id]?.send(.ring)")
        L.append("    }")
    key = ("\\Self.m" if mark == "O" else "\\Self.$m") if count == "1" else ("\\Self.ms" if mark == "O" else "\\Self.$ms")
    L.append(f"    @Outputs(of: {key})")
    if count == "1":
        L.append(f"    private mutating func memberSaid(_ output: {M}.Output) {{")
        L.append("        switch output {\n        case .done:\n            heard = true\n            outputs.heard()\n        }\n    }")
    else:
        L.append(f"    private mutating func memberSaid(_ output: {M}.Output, from id: MemberID<{M}>) {{")
        L.append("        switch output {\n        case .done:\n            heard.insert(id)\n            outputs.heard()\n        }\n    }")
    if k != "N":
        L.append("    @Outputs(of: \\Self.$svc)")
        L.append("    private mutating func svcSaid(_ output: Svc.Output) {")
        L.append("        switch output {\n        case .pong: " + ("ponged = true" if k == "S" else "break") + "\n        }\n    }")
    h = "heard" if count == "1" else "!heard.isEmpty"
    done = h + (" && ponged" if k == "S" else "")
    L.append(f"    @Reachable var done: Bool {{ {done} }}")
    L.append(f"    @Eventually var settles: Bool {{ {done} }}")
    if twin: L.append("    @Invariant var neverDone: Bool { !done }")
    L.append("}")
    return "\n".join(L) + "\n"

def wrap_src(name, inner, mark, count, M, twin):
    L = ["@TLAModel", f"struct {name} {{"]
    if mark == "O": L.append(f"    @Owned private(set) var p = {inner}()")
    else: L.append(f"    @Linked var p = {inner}()")
    L.append("    private(set) var heard = false")
    if count == "1":
        L.append("    private(set) var sent = false")
        L.append("    @Fair @Action mutating func ring() throws {\n        try #when(!sent)")
        L.append("        try p.ring()" if mark == "O" else "        try $p.send(.ring)")
        L.append("        sent = true\n    }")
    else:
        L.append(f"    private(set) var sentIDs: Set<MemberID<{M}>> = []")
        L.append(f"    @Fair @Action mutating func add(_ id: MemberID<{M}>) throws {{\n        try #when(!sentIDs.contains(id))")
        L.append("        try p.add(id)" if mark == "O" else "        try $p.send(.add(id: id))")
        L.append("        sentIDs.insert(id)\n    }")
    key = "\\Self.p" if mark == "O" else "\\Self.$p"
    L.append(f"    @Outputs(of: {key})")
    L.append(f"    private mutating func parentSaid(_ output: {inner}.Output) {{")
    L.append("        switch output {\n        case .heard: heard = true\n        }\n    }")
    L.append("    @Reachable var done: Bool { heard }")
    L.append("    @Eventually var settles: Bool { heard }")
    if twin: L.append("    @Invariant var neverDone: Bool { !done }")
    L.append("}")
    return "\n".join(L) + "\n"

def await_src(name, p, i, k, twin):
    M = mname(p, i, k) + "_Q"
    init = f"{M}(svc: \\Self.$svc)" if k != "N" else f"{M}()"
    L = ["@Fair @TLAModel", f"struct {name} {{"]
    if k != "N": L.append("    @Linked var svc = Svc()")
    L.append(f"    @Linked var m = {init}")
    L.append("    private(set) var got = false")
    if p == "P":
        L.append("    private(set) var finished = false")
        if k == "S": L.append("    private(set) var ponged = false")
        L.append("    private(set) var rang = false")
    L.append("    @Process private mutating func go() async throws {")
    L.append("        got = try await m.ask()")
    if p == "P": L.append("        rang = try await m.ring()")
    L.append("    }")
    L.append("    @Outputs(of: \\Self.$m)")
    on_done = "finished = true" if p == "P" else "break"
    L.append(f"    private mutating func memberSaid(_ output: {M}.Output) {{\n        switch output {{\n        case .done: {on_done}\n        }}\n    }}")
    if k != "N":
        L.append("    @Outputs(of: \\Self.$svc)")
        L.append("    private mutating func svcSaid(_ output: Svc.Output) {\n        switch output {\n        case .pong: " + ("ponged = true" if p == "P" and k == "S" else "break") + "\n        }\n    }")
    done = "got" if p != "P" else "got && rang && finished" + (" && ponged" if k == "S" else "")
    L.append(f"    @Reachable var done: Bool {{ {done} }}")
    L.append(f"    @Eventually var settles: Bool {{ {done} }}")
    if twin: L.append("    @Invariant var neverDone: Bool { !done }")
    L.append("}")
    return "\n".join(L) + "\n"

def shapes():
    for p, i, k in member_variants():
        for kind in ("T", "WO", "WL"):
            for mark in "OL":
                for count in "1C":
                    base = f"{mark}{count}_{p}{i}{k}"
                    yield dict(name=f"{kind}_{base}", kind=kind, mark=mark, count=count, p=p, i=i, k=k)
        yield dict(name=f"AW_{p}{i}{k}", kind="AW", mark="L", count="A", p=p, i=i, k=k)


# Why a shape does not work yet. Each gap names the cause; see shapes.json.
def gap(s):
    member = s["p"] + s["i"] + s["k"]
    if s["count"] == "C":
        # Owned copies whose process awaits an answer on a link their holder gives them stay refused too: their holder
        # would take an input before the copy's call is made (WL_OC_PNA gave 59 states, TLC 58).
        # A supplied send-only link is supported when the copy has no linked child.
        if s["mark"] == "O" and member not in ("NNN", "PNN", "NNS", "NOS", "PNS", "POS"):
            return "copiesThatHoldMembers"            # runtime throws copiesNotBuilt
        if s["mark"] == "L" and s["i"] != "N" and member not in ("NOS", "POS", "POA"):
            return "copiesThatHoldMembers"
    return None

# An owned copy that holds or needs a link has no composer view. For an unwrapped holder
# that supplies the link, the top itself is missing the view. Otherwise a member is missing it.
def composer_gap(s):
    if s["mark"] != "O" or s["count"] != "C":
        return None
    if s["k"] != "N":
        return "notComposable" if s["kind"] == "T" else "memberNotComposable"
    if s["i"] == "L":
        return "memberNotComposable"
    return None

def copies_key(s):
    """The path `#check(copies:)` names the copies by: `ms`, or `p.ms` for copies the wrapped member holds."""
    if s["count"] != "C": return None
    return "ms" if s["kind"] == "T" else "p.ms"

IMPORTS = "import SwiftTLA\nimport SwiftTLAMacros\n\n"

def shape_source(s):
    n = s["name"]
    M = mname(s["p"], s["i"], s["k"]) + ("_Q" if s["kind"] == "AW" else "")
    if s["kind"] == "AW":
        return await_src(n, s["p"], s["i"], s["k"], False)
    if s["kind"] == "T":
        return parent_src(n, s["mark"], s["count"], s["p"], s["i"], s["k"], False)
    inner = f"P_{n}"
    return parent_src(inner, s["mark"], s["count"], s["p"], s["i"], s["k"], False) + "\n" + \
        wrap_src(n, inner, "O" if s["kind"] == "WO" else "L", s["count"], M, False)

def main():
    d = os.path.join(OUT, "Shapes")
    if os.path.exists(d): shutil.rmtree(d)
    os.makedirs(d)
    all_shapes = list(shapes())
    used = set()
    manifest = []
    for s in all_shapes:
        M = mname(s["p"], s["i"], s["k"]) + ("_Q" if s["kind"] == "AW" else "")
        g = gap(s)
        entry = {"name": s["name"], "member": M, "copies": copies_key(s), "gap": g}
        manifest.append(entry)
        used.add(M)
        open(os.path.join(OUT, "Shapes", s["name"] + ".swift"), "w").write(IMPORTS + shape_source(s))
    open(os.path.join(OUT, "Shapes", "Common.swift"), "w").write(COMMON)
    for M in sorted(used):
        q = M.endswith("_Q")
        base = M[:-2] if q else M
        open(os.path.join(OUT, "Shapes", M + ".swift"), "w").write(member_src(base[2], base[3], base[4], q))
    lines = ["// Written by scripts/composition-shapes.py. Do not edit; edit the script and rerun it.", "",
             "@testable import SwiftTLA", "",
             "/// Every shape whose Swift compiles, with the machine the checker explores and the gap it has, if any.",
             "let compiledShapes: [CompiledShape] = ["]
    for e in manifest:
        args = [f'{e["name"]}.Machine.self', f'"{e["name"]}"']
        if e["copies"]: args.append(f'copies: ["{e["copies"]}": 2]')
        if e["gap"]: args.append(f'gap: .{e["gap"]}')
        lines.append(f'    .init({", ".join(args)}),')
    lines += ["]", "", "/// Every shape whose Swift compiles, as the new checker (the composer) explores it, with no system machine.",
              "let composedShapes: [ComposedCase] = ["]
    for s, e in zip(all_shapes, manifest):
        n = e["name"]
        g = composer_gap(s)
        if e["copies"]:
            # Copies are named by ids from a pool of two, as the TLC graphs' `#check(copies:)` bound has them.
            inputs = f'MemberID<{e["member"]}>.pool(2).map {{ {n}.Machine.Action.add(id: $0) }}'
        else:
            inputs = "[]" if n.startswith("AW_") else f"[{n}.Machine.Action.ring]"
        gap_arg = f", gap: .{g}" if g else ""
        lines.append(f'    .init("{n}"{gap_arg}) {{ ({n}(), {inputs}) }},')
    lines += ["]", ""]
    open(os.path.join(OUT, "ShapeCatalog.swift"), "w").write("\n".join(lines))
    with open(os.path.join(OUT, "shapes.json"), "w") as f:
        json.dump(manifest, f, indent=1)
        f.write("\n")
    print(f"{len(manifest)} shapes, {sum(1 for e in manifest if e['gap'] is None)} expected to work")

main()
