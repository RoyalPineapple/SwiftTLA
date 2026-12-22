#!/usr/bin/env python3
"""Mutation checks for the ordinary pinned-TLC evidence gate."""
import contextlib
import io
from pathlib import Path
import runpy
import unittest


script = Path(__file__).resolve().with_name("check-semantic-probes.py")
probes = runpy.run_path(str(script))
cases = list(probes["cases"]())
receipts = [result for _, result in cases]
success = "✔ Test run with 10 tests in 10 suites passed after 39.394 seconds."
# One summary per test product that holds a probe.
done = [success] * probes["products"]()


def accepted(lines):
    with contextlib.redirect_stdout(io.StringIO()):
        return probes["check"]("\n".join(lines))


class SemanticProbeTests(unittest.TestCase):
    def test_unique_receipt_declarations(self):
        self.assertEqual(len(receipts), len(set(receipts)))

    def test_classifies_each_pinned_suite(self):
        tests = script.parent.parent / "Tests"
        inventory = (tests / "TESTING.md").read_text()
        ordinary = {test.split("/", 1)[0] for test, _ in cases}
        for source in (tests / "SwiftTLATests").rglob("*.swift"):
            if ".enabled(if: pinnedTLCIsInstalled)" in source.read_text():
                with self.subTest(suite=source.stem):
                    self.assertTrue(source.stem in ordinary or f"`{source.stem}`" in inventory)

    def test_complete_reordered_log(self):
        self.assertTrue(accepted([*reversed(receipts), *done]))

    def test_skipped_operand_is_not_a_skipped_test(self):
        name = 'Test "Pinned TLC checks skipped division"'
        events = [f"◇ {name} started.", f"✔ {name} passed after 1.0 seconds."]
        self.assertTrue(accepted([*events, *receipts, *done]))
        self.assertFalse(accepted([*events, f"↷ {name} skipped.", *receipts, *done]))

    def test_every_observation_required_once(self):
        self.assertFalse(accepted([*done]))
        for i, observation in enumerate(receipts):
            with self.subTest(observation=observation):
                self.assertFalse(accepted([*receipts[:i], *receipts[i+1:], *done]))
                self.assertFalse(accepted([*receipts, observation, *done]))

    def test_wrong_outcome_and_skipped_or_failed_run(self):
        self.assertFalse(accepted([s.replace("safetyViolation", "completed") for s in receipts] + done))
        self.assertFalse(accepted(receipts))
        self.assertFalse(accepted([*receipts, "Test skipped.", *done]))
        self.assertFalse(accepted([*receipts, *done[1:], success.replace("passed", "failed")]))

    def test_ignores_embedded_summary_and_rejects_multiple_completions(self):
        self.assertFalse(accepted([*receipts, *done[1:], "Diagnostic quotes a prior run: " + success]))
        self.assertFalse(accepted([*receipts, *done[1:], success + " See previous run."]))
        self.assertFalse(accepted([*receipts, *done, success]))
        self.assertFalse(accepted([*receipts, *done[1:]]))
        self.assertFalse(accepted([*receipts, *done[1:], success.replace("10 tests", "0 tests")]))

    def test_xcode_completion_and_mixed_run(self):
        xcode_success = "\U0010105B  Test run with 10 tests in 10 suites passed after 23.093 seconds."
        xcode_failure = "\U00100884  Test run with 5 tests in 2 suites failed after 0.005 seconds with 12 issues."
        self.assertTrue(accepted([*receipts, *done[1:], xcode_success]))
        self.assertFalse(accepted([*receipts, *done[1:], xcode_failure]))
        self.assertFalse(accepted([xcode_failure, *receipts, *done[1:], xcode_success]))

    def test_rejects_unknown_receipt(self):
        self.assertFalse(accepted([*receipts, "Semantic probe · unregistered · TLC=completed", *done]))


if __name__ == "__main__":
    unittest.main()
