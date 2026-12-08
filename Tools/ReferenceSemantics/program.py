"""The small program representation shared by the generator, the reference
interpreter and the Swift renderer.

Programs are plain JSON-compatible values (dicts, lists, strings, ints, bools)
so a corpus file can carry the exact program each reference result came from.

Expressions (lists, first element is the operator):
    ["int", n]            integer literal
    ["bool", b]           Boolean literal (an assigned value or an == / != operand)
    ["case", name]        authored enum case
    ["field", name]       read of a State field at the current point of the step
    ["add"|"sub"|"mul", a, b]                   checked Int arithmetic
    ["lt"|"le"|"gt"|"ge", a, b]                 Int comparison
    ["eq"|"ne", a, b]                           equality on one type
    ["and"|"or", a, b], ["not", a]              Boolean connectives

Statements:
    ["set", field, expr]          state.field.set(expr)
    ["add_assign", field, expr]   state.field += expr
    ["guard", cond]               Guard(cond)
    ["either", [arm, ...]]        Either { When(g1, g2) { body } ... }
                                  arm = {"guards": [cond, ...], "body": [stmt, ...]}
    ["stop"]                      Stop()

Steps of the one sequential Algorithm, in order:
    {"kind": "do",   "label": L, "when": cond or None, "body": [stmt, ...]}
    {"kind": "loop", "label": L, "body": [stmt, ...]}

Fields:
    {"name": n, "type": "Int"|"Bool"|"Mode", "init": init}
    init = {"value": v}        Swift default value (a single initial value)
           {"range": [lo, hi]} Int only: initially: .init(n: lo...hi)
           {"all": true}       Bool or Mode: initially: .init(n: .oneOf(T.all))
"""

INT_MIN = -(2 ** 63)
INT_MAX = 2 ** 63 - 1

ENUM_TYPE = "Mode"
ARITHMETIC = ("add", "sub", "mul")
ORDER = ("lt", "le", "gt", "ge")
EQUALITY = ("eq", "ne")
CONNECTIVES = ("and", "or")


class SubsetError(ValueError):
    """The program is outside the declared core subset."""


def field_types(program):
    return {field["name"]: field["type"] for field in program["fields"]}


def expression_type(expr, types, enum_cases):
    """Returns "Int", "Bool" or "Mode", or raises SubsetError."""
    op = expr[0]
    if op == "int":
        if not isinstance(expr[1], int) or isinstance(expr[1], bool):
            raise SubsetError("integer literal must be an int: %r" % (expr,))
        if not 0 <= expr[1] <= INT_MAX:
            raise SubsetError("integer literal must be a non-negative Int: %r" % (expr,))
        return "Int"
    if op == "bool":
        if not isinstance(expr[1], bool):
            raise SubsetError("Boolean literal must be a bool: %r" % (expr,))
        return "Bool"
    if op == "case":
        if expr[1] not in enum_cases:
            raise SubsetError("unknown enum case: %r" % (expr,))
        return ENUM_TYPE
    if op == "field":
        if expr[1] not in types:
            raise SubsetError("unknown field: %r" % (expr,))
        return types[expr[1]]
    if op in ARITHMETIC:
        _require_field_operand(expr)
        for operand in expr[1:]:
            if expression_type(operand, types, enum_cases) != "Int":
                raise SubsetError("arithmetic needs Int operands: %r" % (expr,))
        return "Int"
    if op in ORDER:
        _require_field_operand(expr)
        for operand in expr[1:]:
            if expression_type(operand, types, enum_cases) != "Int":
                raise SubsetError("ordering needs Int operands: %r" % (expr,))
        return "Bool"
    if op in EQUALITY:
        _require_field_operand(expr)
        left = expression_type(expr[1], types, enum_cases)
        right = expression_type(expr[2], types, enum_cases)
        if left != right:
            raise SubsetError("equality needs one type: %r" % (expr,))
        return "Bool"
    if op in CONNECTIVES:
        for operand in expr[1:]:
            _require_condition(operand, types, enum_cases)
        return "Bool"
    if op == "not":
        _require_condition(expr[1], types, enum_cases)
        return "Bool"
    raise SubsetError("unknown expression: %r" % (expr,))


def _require_condition(expr, types, enum_cases):
    # A condition must be a DSL expression, never a bare Swift literal.
    if expr[0] == "bool":
        raise SubsetError("a condition cannot be a bare literal: %r" % (expr,))
    if expression_type(expr, types, enum_cases) != "Bool":
        raise SubsetError("condition must be Bool: %r" % (expr,))


def _require_field_operand(expr):
    # Literal-only operands would be folded (and overflow-checked) by the
    # Swift compiler itself, not by the DSL. Every operator reads a field.
    if not contains_field(expr):
        raise SubsetError("operator without a field operand: %r" % (expr,))


def contains_field(expr):
    if expr[0] == "field":
        return True
    return any(isinstance(part, list) and contains_field(part) for part in expr[1:])


def contains_arithmetic(expr):
    if expr[0] in ARITHMETIC:
        return True
    return any(isinstance(part, list) and contains_arithmetic(part) for part in expr[1:])


def expression_size(expr):
    return 1 + sum(expression_size(part) for part in expr[1:] if isinstance(part, list))


def check_program(program):
    """Raises SubsetError unless the program is inside the core subset."""
    fields = program["fields"]
    names = [field["name"] for field in fields]
    if not names or len(set(names)) != len(names):
        raise SubsetError("fields must be non-empty and distinct")
    types = field_types(program)
    enum_cases = program.get("enumCases", [])
    if sum(1 for field in fields if field["type"] == ENUM_TYPE) > 1:
        raise SubsetError("at most one authored enum field")
    if any(field["type"] == ENUM_TYPE for field in fields) and len(enum_cases) < 2:
        raise SubsetError("the enum needs at least two cases")
    for field in fields:
        if field["type"] not in ("Int", "Bool", ENUM_TYPE):
            raise SubsetError("unsupported field type: %r" % (field,))
        init = field["init"]
        if set(init) == {"value"}:
            expected = expression_type(_literal(field["type"], init["value"]), types, enum_cases)
            if expected != field["type"]:
                raise SubsetError("default value has the wrong type: %r" % (field,))
            if field["type"] == "Int" and not 0 <= init["value"] <= INT_MAX:
                raise SubsetError("default Int must be a non-negative Int: %r" % (field,))
        elif set(init) == {"range"}:
            low, high = init["range"]
            if field["type"] != "Int" or not 0 <= low <= high <= INT_MAX or high - low > 3:
                raise SubsetError("range needs an Int field and 1 to 4 non-negative values: %r" % (field,))
        elif set(init) == {"all"}:
            if field["type"] not in ("Bool", ENUM_TYPE):
                raise SubsetError("a whole-type domain needs a Bool or enum field: %r" % (field,))
        else:
            raise SubsetError("unknown initial form: %r" % (field,))

    steps = program["steps"]
    if not steps:
        raise SubsetError("the algorithm needs at least one step")
    labels = [step["label"] for step in steps]
    if len(set(labels)) != len(labels) or "Terminating" in labels:
        raise SubsetError("step labels must be distinct and not Terminating")
    for index, step in enumerate(steps):
        if step["kind"] == "loop":
            if index != len(steps) - 1:
                raise SubsetError("a Loop must be the last step")
            if set(step) != {"kind", "label", "body"}:
                raise SubsetError("a Loop takes only a label and a body")
        elif step["kind"] == "do":
            if set(step) != {"kind", "label", "when", "body"}:
                raise SubsetError("a Do takes a label, an optional when and a body")
            if step["when"] is not None:
                _require_condition(step["when"], types, enum_cases)
        else:
            raise SubsetError("unknown step kind: %r" % (step,))
        _check_body(step["body"], types, enum_cases, top_level=True)

    invariants = program["invariants"]
    if not 1 <= len(invariants) <= 2:
        raise SubsetError("one or two invariants")
    invariant_names = [invariant["name"] for invariant in invariants]
    if len(set(invariant_names)) != len(invariant_names):
        raise SubsetError("invariant names must be distinct")
    for invariant in invariants:
        if not invariant["conds"]:
            raise SubsetError("an invariant needs a condition")
        for cond in invariant["conds"]:
            _require_condition(cond, types, enum_cases)
            if contains_arithmetic(cond):
                raise SubsetError("invariants read fields without arithmetic: %r" % (cond,))


def _check_body(body, types, enum_cases, top_level):
    if not body:
        raise SubsetError("a body needs at least one statement")
    eithers = 0
    for index, stmt in enumerate(body):
        op = stmt[0]
        if op in ("set", "add_assign"):
            if stmt[1] not in types:
                raise SubsetError("assignment to an unknown field: %r" % (stmt,))
            value_type = expression_type(stmt[2], types, enum_cases)
            if value_type != types[stmt[1]]:
                raise SubsetError("assignment type mismatch: %r" % (stmt,))
            if op == "add_assign" and types[stmt[1]] != "Int":
                raise SubsetError("+= needs an Int field: %r" % (stmt,))
        elif op == "guard":
            _require_condition(stmt[1], types, enum_cases)
        elif op == "either":
            if not top_level:
                raise SubsetError("Either does not nest")
            eithers += 1
            arms = stmt[1]
            if not 2 <= len(arms) <= 3:
                raise SubsetError("Either has two or three arms")
            for arm in arms:
                if set(arm) != {"guards", "body"} or not 1 <= len(arm["guards"]) <= 2:
                    raise SubsetError("each arm is When with one or two guards")
                for guard in arm["guards"]:
                    _require_condition(guard, types, enum_cases)
                _check_body(arm["body"], types, enum_cases, top_level=False)
        elif op == "stop":
            if not top_level or index != len(body) - 1:
                raise SubsetError("Stop is only the last statement of a step body")
        else:
            raise SubsetError("unknown statement: %r" % (stmt,))
    if eithers > 1:
        raise SubsetError("at most one Either per step")


def _literal(type_name, value):
    if type_name == "Int":
        return ["int", value]
    if type_name == "Bool":
        return ["bool", value]
    return ["case", value]


def has_program_counter(program):
    """Whether the Swift Action enum must declare the Terminating case.

    This is an interface fact needed so the generated source compiles, not a
    semantic rule of the reference: a single unconditional Loop with no Stop
    never finishes, so it has no completion action. Every other algorithm can
    reach (or at least names) the finished location and declares Terminating.
    """
    steps = program["steps"]
    single_loop = len(steps) == 1 and steps[0]["kind"] == "loop"
    return not (single_loop and not _contains_stop(steps[0]["body"]))


def _contains_stop(body):
    for stmt in body:
        if stmt[0] == "stop":
            return True
        if stmt[0] == "either" and any(_contains_stop(arm["body"]) for arm in stmt[1]):
            return True
    return False


def action_names(program):
    names = [step["label"] for step in program["steps"]]
    if has_program_counter(program):
        names.append("Terminating")
    return names
