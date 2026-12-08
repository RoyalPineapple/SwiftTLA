"""Renders programs as `@TLAModel` Swift source in the README surface syntax."""

from program import ENUM_TYPE, action_names

BINARY = {
    "add": "+", "sub": "-", "mul": "*",
    "lt": "<", "le": "<=", "gt": ">", "ge": ">=", "eq": "==", "ne": "!=",
    "and": "&&", "or": "||",
}


def expression(expr, top=True):
    op = expr[0]
    if op == "int":
        return str(expr[1])
    if op == "bool":
        return "true" if expr[1] else "false"
    if op == "case":
        return "%s.%s" % (ENUM_TYPE, expr[1])
    if op == "field":
        return "state.%s" % expr[1]
    if op == "not":
        return "!(%s)" % expression(expr[1])
    text = "%s %s %s" % (expression(expr[1], False), BINARY[op], expression(expr[2], False))
    return text if top else "(%s)" % text


def statements(body, indent):
    pad = " " * indent
    lines = []
    for stmt in body:
        op = stmt[0]
        if op == "set":
            lines.append("%sstate.%s.set(%s)" % (pad, stmt[1], expression(stmt[2])))
        elif op == "add_assign":
            lines.append("%sstate.%s += %s" % (pad, stmt[1], expression(stmt[2])))
        elif op == "guard":
            lines.append("%sGuard(%s)" % (pad, expression(stmt[1])))
        elif op == "stop":
            lines.append("%sStop()" % pad)
        elif op == "either":
            lines.append("%sEither {" % pad)
            for arm in stmt[1]:
                guards = ", ".join(expression(guard) for guard in arm["guards"])
                lines.append("%s    When(%s) {" % (pad, guards))
                lines += statements(arm["body"], indent + 8)
                lines.append("%s    }" % pad)
            lines.append("%s}" % pad)
        else:
            raise ValueError(stmt)
    return lines


def _default(field):
    value = field["init"]["value"]
    if field["type"] == "Int":
        return str(value)
    if field["type"] == "Bool":
        return "true" if value else "false"
    return "%s.%s" % (ENUM_TYPE, value)


def model(program):
    name = program["name"]
    lines = ["@TLAModel", "enum %s {" % name]
    if program["enumCases"]:
        lines += [
            "    enum %s: String, CaseIterable, FiniteTLAValueDomain {" % ENUM_TYPE,
            "        case %s" % ", ".join(program["enumCases"]),
            "        static var defaultValue: Self { .%s }" % program["enumCases"][0],
            "        static let finiteValues = allCases",
            "        var tlaValue: TLAValue { .string(rawValue) }",
            "    }",
            "",
        ]
    lines.append("    struct State {")
    domains = []
    for field in program["fields"]:
        init = field["init"]
        if "value" in init:
            lines.append("        var %s: %s = %s" % (field["name"], field["type"], _default(field)))
        else:
            lines.append("        var %s: %s" % (field["name"], field["type"]))
            if "range" in init:
                domains.append("%s: %d...%d" % (field["name"], init["range"][0], init["range"][1]))
            else:
                domains.append("%s: .oneOf(%s.all)" % (field["name"], field["type"]))
    lines += ["    }", ""]
    lines += [
        "    enum Action: String, CaseIterable, Sendable {",
        "        case %s" % ", ".join(action_names(program)),
        "    }",
        "",
        "    static var spec: TLASpec {",
    ]
    initially = ", initially: .init(%s)" % ", ".join(domains) if domains else ""
    lines.append("        #spec(State.self, actions: Action.self%s) { state in" % initially)
    lines.append('            Algorithm("program") {')
    for step in program["steps"]:
        if step["kind"] == "loop":
            lines.append("                Loop(Action.%s) {" % step["label"])
        elif step["when"] is None:
            lines.append("                Do(Action.%s) {" % step["label"])
        else:
            lines.append("                Do(Action.%s, when: %s) {" % (step["label"], expression(step["when"])))
        lines += statements(step["body"], 20)
        lines.append("                }")
    lines.append("            }")
    for invariant in program["invariants"]:
        lines.append("")
        lines.append('            Invariant("%s") {' % invariant["name"])
        for cond in invariant["conds"]:
            lines.append("                %s" % expression(cond))
        lines.append("            }")
    lines += ["        }", "    }", "}"]
    return "\n".join(lines)


def state_key_interpolation(program):
    parts = []
    for field in program["fields"]:
        suffix = ".rawValue" if field["type"] == ENUM_TYPE else ""
        parts.append("%s=\\($0.state.%s%s)" % (field["name"], field["name"], suffix))
    return '"%s"' % ",".join(parts)


def observe_call(program):
    """The harness call that explores this model (see ReferenceSemanticsDifferentialTests)."""
    name = program["name"]
    return ('observeReferenceSemantics("%s", { try %s.Machine.initialMachines() }, '
            'key: { %s }, action: { $0.rawValue })' % (name, name, state_key_interpolation(program)))


def models_file(programs, seed, count):
    header = [
        "// Generated by Tools/ReferenceSemantics/refsem.py generate --seed %d --count %d. Do not edit." % (seed, count),
        "// No target compiles this file. ReferenceSemanticsDifferentialTests compiles the same model",
        "// sources from corpus.json as an external client; `refsem.py check` keeps both in step.",
        "",
        "import SwiftTLA",
        "import SwiftTLAMacros",
        "",
    ]
    return "\n".join(header + ["\n\n".join(model(program) for program in programs)]) + "\n"
