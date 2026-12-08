"""Reference semantics for the core subset described in program.py.

This is a direct interpreter of the program representation. It is written
from the DSL documents (README.md, Documentation/DSLDesign.md,
Documentation/GeneratedMachines.md), not from the Swift compiler. Each rule
below names the reading it implements; Documentation/ReferenceSemantics.md
lists the rules where the documents left a choice.

R1  One sequential Algorithm. Its control location (pc) starts at the first
    step's label. A step is an action instance enabled only at its location.
R2  A Do step ends by moving pc to the next step's label, or to Done after the
    last step. A Loop step ends by moving pc back to its own label.
R3  Stop() as the last statement of a body moves pc to Done instead.
R4  At Done the only action is Terminating, which leaves the state unchanged
    (a self-loop). A Done state is never a deadlock.
R5  Statements run in order; each read sees every earlier write of the same
    step (DSLDesign "Atomicity and assignment semantics"). `x += e` is
    `x.set(x + e)` with the same ordered reads.
R6  `when:` is a guard evaluated first, on the entry state.
R7  Guard(c) evaluated false disables the path: no successor, no failure.
R8  Int arithmetic is checked on every intermediate result against the
    64-bit Swift Int range. Overflow is an evaluation failure of that path:
    no successor, no partial update. A later overwrite of the same field does
    not cancel it, because the failing operation was already evaluated.
R9  Either: every arm is an alternative path. An arm's When guards run left
    to right; the first false guard disables the arm and skips its remaining
    guards and body. Statements after the Either run once per surviving arm.
R10 && and || evaluate left to right and stop early (a skipped operand cannot
    fail). The core subset puts arithmetic only where this matters through
    guards (When guards and `when:`).
R11 A failing path contributes no successor; other paths of the same action
    instance still contribute theirs (DSLDesign "An evaluation path that fails
    contributes no successor. Checking retains successors from other
    successful paths").
R12 A state is stuck when pc is not Done and no action has a successor.
    Failures are reported separately (see stuckWithFailure).
"""

from program import INT_MAX, INT_MIN

DONE = "Done"


class EvaluationFailure(Exception):
    """An evaluation failure of one path (only Int overflow in the core)."""


def checked(value):
    if value < INT_MIN or value > INT_MAX:
        raise EvaluationFailure("overflow: %d" % value)
    return value


def evaluate(expr, env):
    op = expr[0]
    if op in ("int", "bool", "case"):
        return expr[1]
    if op == "field":
        return env[expr[1]]
    if op == "add":
        return checked(evaluate(expr[1], env) + evaluate(expr[2], env))
    if op == "sub":
        return checked(evaluate(expr[1], env) - evaluate(expr[2], env))
    if op == "mul":
        return checked(evaluate(expr[1], env) * evaluate(expr[2], env))
    if op == "lt":
        return evaluate(expr[1], env) < evaluate(expr[2], env)
    if op == "le":
        return evaluate(expr[1], env) <= evaluate(expr[2], env)
    if op == "gt":
        return evaluate(expr[1], env) > evaluate(expr[2], env)
    if op == "ge":
        return evaluate(expr[1], env) >= evaluate(expr[2], env)
    if op == "eq":
        return evaluate(expr[1], env) == evaluate(expr[2], env)
    if op == "ne":
        return evaluate(expr[1], env) != evaluate(expr[2], env)
    if op == "and":
        return evaluate(expr[1], env) and evaluate(expr[2], env)
    if op == "or":
        return evaluate(expr[1], env) or evaluate(expr[2], env)
    if op == "not":
        return not evaluate(expr[1], env)
    raise ValueError("unknown expression %r" % (expr,))


# A path outcome is ("ok", env, stopped) or ("fail",). Disabled paths produce
# no outcome at all.

def run_statements(body, env, stopped=False):
    """Runs a statement list from env and returns every path outcome."""
    if not body:
        return [("ok", env, stopped)]
    stmt, rest = body[0], body[1:]
    op = stmt[0]
    if op in ("set", "add_assign"):
        try:
            value = evaluate(stmt[2], env)
            if op == "add_assign":
                value = checked(env[stmt[1]] + value)
        except EvaluationFailure:
            return [("fail",)]
        return run_statements(rest, _with(env, stmt[1], value), stopped)
    if op == "guard":
        try:
            enabled = evaluate(stmt[1], env)
        except EvaluationFailure:
            return [("fail",)]
        return run_statements(rest, env, stopped) if enabled else []
    if op == "stop":
        return run_statements(rest, env, True)
    if op == "either":
        outcomes = []
        for arm in stmt[1]:
            enabled = True
            try:
                for guard in arm["guards"]:
                    if not evaluate(guard, env):
                        enabled = False
                        break
            except EvaluationFailure:
                outcomes.append(("fail",))
                continue
            if enabled:
                outcomes += run_statements(arm["body"] + rest, env, stopped)
        return outcomes
    raise ValueError("unknown statement %r" % (stmt,))


def _with(env, name, value):
    updated = dict(env)
    updated[name] = value
    return updated


def step_outcomes(program, index, env):
    """Path outcomes of step `index` from env, as ("ok", pc', env') / ("fail",)."""
    steps = program["steps"]
    step = steps[index]
    if step["kind"] == "do" and step["when"] is not None:
        try:
            if not evaluate(step["when"], env):
                return []
        except EvaluationFailure:
            return [("fail",)]
    if step["kind"] == "loop":
        after = step["label"]
    elif index + 1 < len(steps):
        after = steps[index + 1]["label"]
    else:
        after = DONE
    results = []
    for outcome in run_statements(step["body"], env):
        if outcome[0] == "fail":
            results.append(outcome)
        else:
            _, next_env, stopped = outcome
            results.append(("ok", DONE if stopped else after, next_env))
    return results


def initial_environments(program):
    domains = []
    for field in program["fields"]:
        init = field["init"]
        if "value" in init:
            domains.append([init["value"]])
        elif "range" in init:
            low, high = init["range"]
            domains.append(list(range(low, high + 1)))
        elif field["type"] == "Bool":
            domains.append([False, True])
        else:
            domains.append(list(program["enumCases"]))
    environments = [{}]
    for field, domain in zip(program["fields"], domains):
        environments = [_with(env, field["name"], value) for env in environments for value in domain]
    return environments


def freeze(program, pc, env):
    return (pc,) + tuple(env[field["name"]] for field in program["fields"])


def thaw(program, state):
    return state[0], {field["name"]: value for field, value in zip(program["fields"], state[1:])}


def state_key(program, env):
    """The application-visible State, spelled as the Swift harness spells it."""
    parts = []
    for field in program["fields"]:
        value = env[field["name"]]
        if isinstance(value, bool):
            text = "true" if value else "false"
        else:
            text = str(value)
        parts.append("%s=%s" % (field["name"], text))
    return ",".join(parts)


class StateLimitExceeded(Exception):
    pass


def explore(program, maximum_states):
    """Complete reachable graph over (pc, State). Raises StateLimitExceeded."""
    labels = [step["label"] for step in program["steps"]]
    first = labels[0]
    initial = []
    for env in initial_environments(program):
        state = freeze(program, first, env)
        if state not in initial:
            initial.append(state)
    seen = {state: i for i, state in enumerate(initial)}
    order = list(initial)
    edges = set()
    failures = set()
    stuck = set()
    head = 0
    while head < len(order):
        state = order[head]
        head += 1
        pc, env = thaw(program, state)
        successors = []
        failed = False
        if pc == DONE:
            successors.append(("Terminating", state))
        else:
            index = labels.index(pc)
            for outcome in step_outcomes(program, index, env):
                if outcome[0] == "fail":
                    failed = True
                else:
                    successors.append((labels[index], freeze(program, outcome[1], outcome[2])))
        if failed:
            failures.add((state, pc))
        if not successors:
            stuck.add(state)
        for action, target in successors:
            if target not in seen:
                if len(order) >= maximum_states:
                    raise StateLimitExceeded(maximum_states)
                seen[target] = len(order)
                order.append(target)
            edges.add((state, action, target))
    return {"initial": initial, "states": order, "edges": edges, "failures": failures, "stuck": stuck}


def invariant_holds(invariant, env):
    return all(evaluate(cond, env) for cond in invariant["conds"])


def reference_result(program, maximum_states):
    """The JSON-ready reference result for one program."""
    graph = explore(program, maximum_states)

    def key(state):
        return state_key(program, thaw(program, state)[1])

    failing_states = {state for state, _ in graph["failures"]}
    invariants = {}
    for invariant in program["invariants"]:
        violating = sorted({key(state) for state in graph["states"]
                            if not invariant_holds(invariant, thaw(program, state)[1])})
        invariants[invariant["name"]] = {"holds": not violating, "violatingStates": violating}
    full_index = {state: i for i, state in enumerate(graph["states"])}
    return {
        "fullStateCount": len(graph["states"]),
        "initialStates": sorted({key(state) for state in graph["initial"]}),
        "states": sorted({key(state) for state in graph["states"]}),
        "edges": sorted({"%s | %s | %s" % (key(s), a, key(t)) for s, a, t in graph["edges"]}),
        "failures": sorted({"%s | %s" % (key(s), a) for s, a in graph["failures"]}),
        "deadlocks": sorted({key(state) for state in graph["stuck"] if state not in failing_states}),
        "stuckWithFailure": sorted({key(state) for state in graph["stuck"] if state in failing_states}),
        "invariants": invariants,
        # Informational: the complete graph including the control location.
        # The Swift harness compares only its size (see ReferenceSemantics.md).
        "fullGraph": {
            "states": ["%s @ %s" % (key(state), state[0]) for state in graph["states"]],
            "edges": sorted([full_index[s], a, full_index[t]] for s, a, t in graph["edges"]),
        },
    }
