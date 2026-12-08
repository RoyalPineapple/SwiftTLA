"""Unit tests: the reference on hand-computed programs, and the generator."""

import random
import unittest

from emit_swift import model, models_file
from generator import MAXIMUM_STATES, generate_program
from program import INT_MAX, SubsetError, check_program
from reference import DONE, explore, reference_result

BIG = INT_MAX


def F(name):
    return ["field", name]


def I(value):
    return ["int", value]


def program(fields, steps, invariants=None, cases=None):
    result = {
        "name": "Tiny",
        "fields": fields,
        "enumCases": cases or [],
        "steps": steps,
        "invariants": invariants or [{"name": "inv0", "conds": [["ge", F(fields[0]["name"]), I(0)]]}],
    }
    check_program(result)
    return result


def int_field(name, value=None, low=None, high=None):
    init = {"value": value} if value is not None else {"range": [low, high]}
    return {"name": name, "type": "Int", "init": init}


def do(label, body, when=None):
    return {"kind": "do", "label": label, "when": when, "body": body}


def loop(label, body):
    return {"kind": "loop", "label": label, "body": body}


def arm(guards, body):
    return {"guards": guards, "body": body}


class OrderedAssignmentTests(unittest.TestCase):
    def test_later_reads_see_earlier_writes(self):
        # DSLDesign: with x initially 1, `x += 1; y.set(x)` gives x == 2 and y == 2.
        p = program([int_field("x", 1), int_field("y", 0)],
                    [do("copy", [["add_assign", "x", I(1)], ["set", "y", F("x")]])])
        result = reference_result(p, 10)
        self.assertEqual(result["edges"], ["x=1,y=0 | copy | x=2,y=2", "x=2,y=2 | Terminating | x=2,y=2"])

    def test_reversed_writes_copy_the_new_value(self):
        # DSLDesign: previous.set(count); count.set(0) from 7 keeps 7; reversed both become zero.
        forward = program([int_field("count", 7), int_field("previous", 0)],
                          [do("reset", [["set", "previous", F("count")], ["set", "count", I(0)]])])
        backward = program([int_field("count", 7), int_field("previous", 0)],
                           [do("reset", [["set", "count", I(0)], ["set", "previous", F("count")]])])
        self.assertIn("count=0,previous=7", reference_result(forward, 10)["states"])
        self.assertIn("count=0,previous=0", reference_result(backward, 10)["states"])


class CheckedArithmeticTests(unittest.TestCase):
    def test_overflow_is_a_failure_with_no_successor(self):
        p = program([int_field("x", low=BIG - 1, high=BIG)], [do("bump", [["add_assign", "x", I(1)]])])
        result = reference_result(p, 10)
        self.assertEqual(result["initialStates"], ["x=%d" % (BIG - 1), "x=%d" % BIG])
        self.assertEqual(result["failures"], ["x=%d | bump" % BIG])
        self.assertIn("x=%d | bump | x=%d" % (BIG - 1, BIG), result["edges"])
        # The overflowing start is stuck and fails; it is reported as a failure, not a deadlock.
        self.assertEqual(result["stuckWithFailure"], ["x=%d" % BIG])
        self.assertEqual(result["deadlocks"], [])
        # Reaching x == BIG from BIG - 1 finishes the algorithm, which is not stuck.
        self.assertEqual(result["fullStateCount"], 3)

    def test_overwritten_assignment_still_overflows(self):
        # x.set(x + BIG); x.set(0): the first operation is evaluated, so the path fails.
        p = program([int_field("x", 1)], [do("s0", [["set", "x", ["add", F("x"), I(BIG)]], ["set", "x", I(0)]])])
        result = reference_result(p, 10)
        self.assertEqual(result["failures"], ["x=1 | s0"])
        self.assertEqual(result["edges"], [])
        self.assertEqual(result["stuckWithFailure"], ["x=1"])

    def test_intermediate_overflow_fails_even_when_the_final_value_fits(self):
        p = program([int_field("x", 1)], [do("s0", [["set", "x", ["sub", ["add", F("x"), I(BIG)], I(BIG)]]])])
        self.assertEqual(reference_result(p, 10)["failures"], ["x=1 | s0"])

    def test_multiplication_overflow(self):
        p = program([int_field("x", 2)], [loop("tick", [["set", "x", ["mul", F("x"), I(2 ** 62)]]])])
        result = reference_result(p, 10)
        self.assertEqual(result["failures"], ["x=2 | tick"])

    def test_failure_before_a_false_guard_is_kept_and_after_it_is_not(self):
        before = program([int_field("x", 1)], [do("s0", [["add_assign", "x", I(BIG)], ["guard", ["lt", F("x"), I(0)]]])])
        after = program([int_field("x", 1)], [do("s0", [["guard", ["lt", F("x"), I(0)]], ["add_assign", "x", I(BIG)]])])
        self.assertEqual(reference_result(before, 10)["failures"], ["x=1 | s0"])
        result = reference_result(after, 10)
        self.assertEqual(result["failures"], [])
        self.assertEqual(result["deadlocks"], ["x=1"])


class EitherTests(unittest.TestCase):
    def test_every_enabled_arm_is_a_successor(self):
        p = program([int_field("x", 0)], [loop("tick", [["either", [
            arm([["lt", F("x"), I(2)]], [["add_assign", "x", I(1)]]),
            arm([["eq", F("x"), I(1)]], [["set", "x", I(5)]]),
        ]]])])
        result = reference_result(p, 10)
        self.assertEqual(sorted(result["edges"]), [
            "x=0 | tick | x=1", "x=1 | tick | x=2", "x=1 | tick | x=5"])
        self.assertEqual(result["deadlocks"], ["x=2", "x=5"])

    def test_a_false_guard_skips_the_remaining_guards(self):
        # When(x > 5, x + BIG > 0): the overflowing guard is never evaluated at x == 0.
        p = program([int_field("x", 0)], [do("s0", [["either", [
            arm([["gt", F("x"), I(5)], ["gt", ["add", F("x"), I(BIG)], I(0)]], [["set", "x", I(9)]]),
            arm([["eq", F("x"), I(0)]], [["set", "x", I(1)]]),
        ]]])])
        result = reference_result(p, 10)
        self.assertEqual(result["failures"], [])
        self.assertIn("x=0 | s0 | x=1", result["edges"])

    def test_a_failing_arm_keeps_the_other_arms_successors(self):
        p = program([int_field("x", 1)], [do("s0", [["either", [
            arm([["gt", F("x"), I(0)]], [["add_assign", "x", I(BIG)]]),
            arm([["gt", F("x"), I(0)]], [["set", "x", I(7)]]),
        ]]])])
        result = reference_result(p, 10)
        self.assertEqual(result["failures"], ["x=1 | s0"])
        self.assertIn("x=1 | s0 | x=7", result["edges"])
        self.assertEqual(result["stuckWithFailure"], [])

    def test_statements_after_either_run_once_per_arm(self):
        p = program([int_field("x", 0), int_field("y", 0)], [do("s0", [
            ["either", [arm([["eq", F("x"), I(0)]], [["set", "x", I(1)]]),
                        arm([["eq", F("x"), I(0)]], [["set", "x", I(2)]])]],
            ["set", "y", ["add", F("x"), I(10)]],
        ])])
        result = reference_result(p, 10)
        self.assertEqual(sorted(e for e in result["edges"] if "| s0 |" in e),
                         ["x=0,y=0 | s0 | x=1,y=11", "x=0,y=0 | s0 | x=2,y=12"])


class ControlTests(unittest.TestCase):
    def test_disabled_step_is_a_deadlock_and_done_is_not(self):
        p = program([int_field("x", low=0, high=1)], [do("s0", [["add_assign", "x", I(1)]], when=["gt", F("x"), I(0)])])
        result = reference_result(p, 10)
        self.assertEqual(result["deadlocks"], ["x=0"])
        self.assertIn("x=2 | Terminating | x=2", result["edges"])

    def test_steps_run_in_sequence_then_finish(self):
        p = program([int_field("x", 0)], [do("s0", [["add_assign", "x", I(1)]]), do("s1", [["add_assign", "x", I(10)]])])
        graph = explore(p, 10)
        self.assertEqual([s[0] for s in graph["states"]], ["s0", "s1", DONE])
        self.assertEqual(reference_result(p, 10)["states"], ["x=0", "x=1", "x=11"])

    def test_stop_finishes_a_loop(self):
        p = program([int_field("x", 0)], [loop("tick", [["add_assign", "x", I(1)], ["stop"]])])
        result = reference_result(p, 10)
        self.assertEqual(result["edges"], ["x=0 | tick | x=1", "x=1 | Terminating | x=1"])

    def test_loop_repeats_and_projected_states_merge_control(self):
        # Two full states share x=1 (before s0 and at the loop); the projection merges them.
        p = program([int_field("x", 1)], [do("s0", [["set", "x", I(1)]]), loop("tick", [["guard", ["lt", F("x"), I(1)]]])])
        result = reference_result(p, 10)
        self.assertEqual(result["fullStateCount"], 2)
        self.assertEqual(result["states"], ["x=1"])
        self.assertEqual(result["deadlocks"], ["x=1"])

    def test_when_guard_reads_the_entry_state(self):
        p = program([int_field("x", 0)], [do("s0", [["add_assign", "x", I(1)]], when=["eq", F("x"), I(0)])])
        self.assertIn("x=0 | s0 | x=1", reference_result(p, 10)["edges"])

    def test_connectives_short_circuit(self):
        p = program([int_field("x", 0)], [do("s0", [["guard", ["or", ["eq", F("x"), I(0)], ["gt", ["add", F("x"), I(BIG)], I(0)]]],
                                                    ["set", "x", I(3)]])])
        result = reference_result(p, 10)
        self.assertEqual(result["failures"], [])
        self.assertIn("x=0 | s0 | x=3", result["edges"])


class InvariantAndValueTests(unittest.TestCase):
    def test_invariant_verdict_and_violating_states(self):
        p = program([int_field("x", 0)], [loop("tick", [["guard", ["lt", F("x"), I(3)]], ["add_assign", "x", I(1)]])],
                    invariants=[{"name": "small", "conds": [["lt", F("x"), I(2)]]}])
        result = reference_result(p, 10)
        self.assertEqual(result["invariants"], {"small": {"holds": False, "violatingStates": ["x=2", "x=3"]}})

    def test_bool_and_enum_domains_and_keys(self):
        p = program([int_field("x", 0), {"name": "flag", "type": "Bool", "init": {"all": True}},
                     {"name": "mode", "type": "Mode", "init": {"all": True}}],
                    [do("s0", [["set", "flag", ["eq", F("flag"), ["bool", False]]], ["set", "mode", ["case", "red"]]])],
                    cases=["red", "green"])
        result = reference_result(p, 20)
        self.assertEqual(len(result["initialStates"]), 4)
        self.assertIn("x=0,flag=true,mode=green | s0 | x=0,flag=false,mode=red", result["edges"])


class GeneratorTests(unittest.TestCase):
    def test_generation_is_deterministic_for_a_seed(self):
        first = [generate_program(77, i) for i in range(8)]
        second = [generate_program(77, i) for i in range(8)]
        self.assertEqual(first, second)
        self.assertEqual(models_file([p for p, _ in first], 77, 8), models_file([p for p, _ in second], 77, 8))
        self.assertNotEqual(first, [generate_program(78, i) for i in range(8)])

    def test_every_generated_program_is_inside_the_core_subset(self):
        for seed in (1, 2, 2026, 99991):
            for index in range(40):
                generated, _ = generate_program(seed, index)
                check_program(generated)
                result = reference_result(generated, MAXIMUM_STATES)
                self.assertLessEqual(result["fullStateCount"], MAXIMUM_STATES)
                text = model(generated)
                self.assertNotIn("[", text)
                self.assertTrue(text.startswith("@TLAModel\nenum %s {" % generated["name"]))

    def test_subset_check_rejects_literal_only_operators(self):
        bad = {"name": "Bad", "fields": [int_field("x", 0)], "enumCases": [],
               "steps": [do("s0", [["set", "x", ["add", I(1), I(2)]]])],
               "invariants": [{"name": "inv0", "conds": [["ge", F("x"), I(0)]]}]}
        with self.assertRaises(SubsetError):
            check_program(bad)

    def test_subset_check_rejects_stop_before_the_end(self):
        bad = {"name": "Bad", "fields": [int_field("x", 0)], "enumCases": [],
               "steps": [do("s0", [["stop"], ["set", "x", I(1)]])],
               "invariants": [{"name": "inv0", "conds": [["ge", F("x"), I(0)]]}]}
        with self.assertRaises(SubsetError):
            check_program(bad)

    def test_random_interpreter_agrees_with_independent_brute_force(self):
        # A second, deliberately naive evaluation of straight-line Do bodies:
        # enumerate statements with Python's own arbitrary-precision integers
        # and mark overflow afterwards. It must agree with the interpreter on
        # every straight-line body the generator can produce.
        rng = random.Random(5)
        for _ in range(300):
            x = rng.choice([0, 1, 2, BIG - 1, BIG])
            amount = rng.choice([1, 2, BIG, 2 ** 62])
            body = [["add_assign", "x", I(amount)], ["set", "x", ["sub", F("x"), I(1)]]]
            p = program([int_field("x", x)], [do("s0", body)])
            result = reference_result(p, 10)
            overflow = x + amount > BIG
            self.assertEqual(bool(result["failures"]), overflow)
            if not overflow:
                self.assertIn("x=%d | s0 | x=%d" % (x, x + amount - 1), result["edges"])


if __name__ == "__main__":
    unittest.main()
