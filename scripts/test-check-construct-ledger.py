"""Regression cases for the construct ledger checker."""

import json
from pathlib import Path
import runpy
import tempfile
import unittest

checker = runpy.run_path(str(Path(__file__).with_name("check-construct-ledger.py")))
check = checker["check"]
render_status = checker["render_status"]


class RetiredConstructTests(unittest.TestCase):
    def check_rows(self, rows):
        with tempfile.TemporaryDirectory() as directory:
            ledger = Path(directory) / "ledger.json"
            ledger.write_text(json.dumps({"schemaVersion": 1, "constructs": rows}), encoding="utf-8")
            return check(directory, "ledger.json")

    def test_retired_rows_are_visible_without_counting_as_active_coverage(self):
        base = {"title": "Historical check", "tests": [], "layers": [], "open": ""}
        retired = dict(base, id="Old", state="retired", note="The checked evaluator was removed.")
        closed = dict(base, id="Current", state="closed")
        errors, warnings, reports = self.check_rows([retired, closed])
        self.assertEqual(errors, [])
        self.assertEqual(warnings, ["Current: closed but names no guarding test"])
        status = render_status(reports, errors, "check-ledger")
        self.assertIn("Rows: 2 (1 closed, 0 open, 1 retired)", status)
        self.assertIn("`Old`", status)
        self.assertIn(retired["note"], status)

    def test_retired_rows_require_a_reason_and_cannot_claim_current_evidence(self):
        retired = {"id": "Old", "title": "Historical check", "tests": [], "layers": [], "open": "", "state": "retired"}
        errors, _, _ = self.check_rows([retired])
        self.assertTrue(any("retirement reason" in error for error in errors))

        retired.update(note="The old code was removed.", layers=["corpus"])
        errors, _, _ = self.check_rows([retired])
        self.assertTrue(any("current evidence" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
