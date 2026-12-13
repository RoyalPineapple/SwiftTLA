"""Mutation checks for the ordinary pinned-TLC evidence gate."""
import contextlib
import io
from pathlib import Path
import runpy
import unittest


probes = runpy.run_path(str(Path(__file__).with_name("check-semantic-probes.py")))
receipts = [result for _, result in probes["cases"]()]
success = "✔ Test run with 7 tests in 7 suites passed after 39.394 seconds."


def accepted(lines):
    with contextlib.redirect_stdout(io.StringIO()):
        return probes["check"]("\n".join(lines))


class SemanticProbeTests(unittest.TestCase):
    def test_complete_reordered_log(self):
        self.assertTrue(accepted([*reversed(receipts), success]))

    def test_every_observation_required_once(self):
        self.assertFalse(accepted([success]))
        for i, observation in enumerate(receipts):
            with self.subTest(observation=observation):
                self.assertFalse(accepted([*receipts[:i], *receipts[i+1:], success]))
                self.assertFalse(accepted([*receipts, observation, success]))

    def test_wrong_outcome_and_skipped_or_failed_run(self):
        self.assertFalse(accepted([s.replace("safetyViolation", "completed") for s in receipts] + [success]))
        self.assertFalse(accepted(receipts))
        self.assertFalse(accepted([*receipts, "Test skipped.", success]))
        self.assertFalse(accepted([*receipts, success.replace("passed", "failed")]))


if __name__ == "__main__":
    unittest.main()
