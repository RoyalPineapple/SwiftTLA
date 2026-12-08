"""Deterministic random programs inside the core subset of program.py.

Every random choice comes from one random.Random seeded with a string, which
Python hashes with SHA-512 (seed version 2), so a (seed, index) pair gives the
same program on every machine and Python 3 release.
"""

import random

from program import ENUM_TYPE, INT_MAX, check_program, contains_field, expression_size
from reference import StateLimitExceeded, explore

ENUM_CASES = ["red", "green", "blue"]
BIG = INT_MAX            # Int.max: any positive addition overflows
HALF = 2 ** 62           # doubling twice overflows
MAXIMUM_STATES = 120     # programs with larger graphs are resampled
MINIMUM_EDGES = 3         # programs stuck almost at once are resampled
MAXIMUM_ATTEMPTS = 500


class _Builder:
    def __init__(self, rng):
        self.rng = rng
        self.ints = []
        self.flag = None
        self.mode = None
        self.cases = []

    # Values -------------------------------------------------------------

    def literal(self):
        roll = self.rng.random()
        if roll < 0.06:
            return ["int", BIG]
        if roll < 0.10:
            return ["int", HALF]
        return ["int", self.rng.randint(0, 4)]

    def int_field(self):
        return ["field", self.rng.choice(self.ints)]

    def int_expr(self, depth):
        if depth == 0 or self.rng.random() < 0.45:
            return self.int_field() if self.rng.random() < 0.6 else self.literal()
        op = self.rng.choices(["add", "sub", "mul"], weights=[45, 35, 20])[0]
        left, right = self.int_expr(depth - 1), self.int_expr(depth - 1)
        expr = [op, left, right]
        if not contains_field(expr):
            expr[1] = self.int_field()
        if expression_size(expr) > 7:
            return [op, self.int_field(), self.literal()]
        return expr

    def comparison(self, simple=False):
        # Swift type-checks each condition through overloaded operators, so a
        # condition stays small: an arithmetic operand only when it stands alone.
        op = self.rng.choice(["lt", "le", "gt", "ge", "eq", "ne"])
        left = self.int_field() if simple else self.int_expr(1)
        right = self.int_field() if self.rng.random() < 0.3 else self.literal()
        if not contains_field([op, left, right]):
            left = self.int_field()
        if op in ("le", "gt") and right == ["int", BIG]:
            # `e <= Int.max` and `e > Int.max` are decided without evaluating e. The
            # compiler emits them as a guard Swift rejects under warnings-as-errors
            # (see boundaryComparisonCompilesWarningFree), so the generator avoids them.
            right = ["int", HALF]
        return [op, left, right]

    def atom(self, simple=False):
        kinds = ["int"] * 5
        if self.flag:
            kinds += ["flag"] * 2
        if self.mode:
            kinds += ["mode"] * 2
        kind = self.rng.choice(kinds)
        if kind == "int":
            return self.comparison(simple)
        if kind == "flag":
            return [self.rng.choice(["eq", "ne"]), ["field", self.flag], ["bool", self.rng.random() < 0.5]]
        return [self.rng.choice(["eq", "ne"]), ["field", self.mode], ["case", self.rng.choice(self.cases)]]

    def condition(self, depth):
        roll = self.rng.random()
        if depth == 0 or roll < 0.6:
            return self.atom()
        if roll < 0.7:
            return ["not", self.atom(simple=True)]
        return [self.rng.choice(["and", "or"]), self.atom(simple=True), self.atom(simple=True)]

    def invariant_atom(self):
        # Field reads and literals only: invariants never evaluate arithmetic.
        kinds = ["int"] * 4 + (["flag"] if self.flag else []) + (["mode"] if self.mode else [])
        kind = self.rng.choice(kinds)
        if kind == "int":
            op = self.rng.choice(["lt", "le", "gt", "ge", "eq", "ne"])
            right = self.int_field() if self.rng.random() < 0.3 else ["int", self.rng.randint(0, 6)]
            return [op, self.int_field(), right]
        if kind == "flag":
            return [self.rng.choice(["eq", "ne"]), ["field", self.flag], ["bool", self.rng.random() < 0.5]]
        return [self.rng.choice(["eq", "ne"]), ["field", self.mode], ["case", self.rng.choice(self.cases)]]

    # Statements ---------------------------------------------------------

    def simple_statement(self):
        kinds = ["set_int"] * 3 + ["add"] * 4 + ["guard"]
        if self.flag:
            kinds += ["set_flag"] * 2
        if self.mode:
            kinds += ["set_mode"] * 2
        kind = self.rng.choice(kinds)
        if kind == "set_int":
            return ["set", self.rng.choice(self.ints), self.int_expr(2)]
        if kind == "add":
            amount = ["int", 1] if self.rng.random() < 0.5 else self.int_expr(1)
            return ["add_assign", self.rng.choice(self.ints), amount]
        if kind == "guard":
            return ["guard", self.condition(1)]
        if kind == "set_flag":
            roll = self.rng.random()
            if roll < 0.4:
                value = ["bool", self.rng.random() < 0.5]
            elif roll < 0.7:
                value = ["eq", ["field", self.flag], ["bool", False]]
            else:
                value = self.comparison()
            return ["set", self.flag, value]
        return ["set", self.mode, ["case", self.rng.choice(self.cases)]]

    def either(self):
        arms = []
        for _ in range(self.rng.randint(2, 3)):
            guards = [self.condition(1) for _ in range(self.rng.randint(1, 2))]
            body = [self.simple_statement() for _ in range(self.rng.randint(1, 2))]
            arms.append({"guards": guards, "body": body})
        return ["either", arms]

    def body(self, either_weight, stop_chance):
        statements = [self.simple_statement() for _ in range(self.rng.randint(1, 2))]
        if self.rng.random() < either_weight:
            statements.insert(self.rng.randint(0, len(statements)), self.either())
        if self.rng.random() < stop_chance:
            statements.append(["stop"])
        return statements

    # Program ------------------------------------------------------------

    def program(self, name):
        rng = self.rng
        fields = []
        for i in range(rng.randint(1, 3)):
            field_name = "x%d" % i
            self.ints.append(field_name)
            roll = rng.random()
            if roll < 0.08:
                init = {"range": [BIG - 1, BIG]}
            elif roll < 0.5:
                init = {"value": rng.randint(0, 3)}
            else:
                low = rng.randint(0, 3)
                init = {"range": [low, low + rng.randint(0, 2)]}
            fields.append({"name": field_name, "type": "Int", "init": init})
        if rng.random() < 0.6:
            self.flag = "flag"
            init = {"value": rng.random() < 0.5} if rng.random() < 0.5 else {"all": True}
            fields.append({"name": "flag", "type": "Bool", "init": init})
        enum_cases = []
        if rng.random() < 0.6:
            self.mode = "mode"
            enum_cases = ENUM_CASES[:rng.randint(2, 3)]
            self.cases = enum_cases
            init = {"value": enum_cases[0]} if rng.random() < 0.5 else {"all": True}
            fields.append({"name": "mode", "type": ENUM_TYPE, "init": init})

        steps = []
        for i in range(rng.randint(0, 3)):
            when = self.condition(1) if rng.random() < 0.5 else None
            steps.append({"kind": "do", "label": "s%d" % i, "when": when,
                          "body": self.body(either_weight=0.3, stop_chance=0.12)})
        if not steps or rng.random() < 0.6:
            steps.append({"kind": "loop", "label": "tick", "body": self.body(either_weight=0.6, stop_chance=0.2)})

        invariants = []
        for i in range(rng.randint(1, 2)):
            conds = [self.invariant_atom() for _ in range(rng.randint(1, 2))]
            invariants.append({"name": "inv%d" % i, "conds": conds})

        return {"name": name, "fields": fields, "enumCases": enum_cases, "steps": steps, "invariants": invariants}


def model_name(seed, index):
    return "RefSem%dM%02d" % (seed, index)


def generate_program(seed, index):
    """Returns (program, attempt) for the first attempt whose graph is small but not trivial."""
    name = model_name(seed, index)
    for attempt in range(MAXIMUM_ATTEMPTS):
        rng = random.Random("swifttla-reference-semantics:%d:%d:%d" % (seed, index, attempt))
        program = _Builder(rng).program(name)
        check_program(program)
        try:
            graph = explore(program, MAXIMUM_STATES)
        except StateLimitExceeded:
            continue
        if len(graph["edges"]) < MINIMUM_EDGES:
            continue
        return program, attempt
    raise RuntimeError("no bounded program for seed %d index %d" % (seed, index))
