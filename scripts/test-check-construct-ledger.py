#!/usr/bin/env python3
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


class LanguageInventoryTests(unittest.TestCase):
    def language(self):
        return {
            "entryRevision": "a" * 40,
            "reviewedRevision": "b" * 40,
            "wholeInventoryConstructs": ["Original"],
            "cases": [{
                "id": "T02",
                "family": "Turn",
                "placement": "require(predicate)",
                "entryRule": "A false guard has no successor.",
                "entryDisposition": "supported",
                "sources": ["Compiler.swift"],
                "relatedConstructs": ["Original"],
                "testLeads": [],
                "remaining": "Check the generated edge.",
            }],
            "entryMacros": [],
            "observations": [{
                "cases": ["T02"], "revision": "c" * 40, "sha256": "d" * 64,
                "artifact": "client.log", "scope": "A disabled guard and an enabled no-op.",
            }],
        }

    def validate(self, language):
        errors = []
        checker["validate_language"](language, {"Original"}, errors)
        return errors

    def test_inventory_links_retained_artifacts_and_historical_constructs(self):
        self.assertEqual(self.validate(self.language()), [])

    def test_dangling_links_and_unbound_observations_are_rejected(self):
        language = self.language()
        language["cases"][0]["relatedConstructs"] = ["Removed"]
        language["observations"][0].update(cases=["Missing"], sha256="")
        errors = self.validate(language)
        self.assertIn("language: unknown related construct Removed", errors)
        self.assertIn("language observations[0]: unknown case Missing", errors)
        self.assertIn("language observations[0]: requires sha256", errors)


class SourceAnchorTests(unittest.TestCase):
    def anchor_errors(self, sources):
        language = {"cases": [{"id": "T02", "sources": sources}]}
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "Reader.swift").write_text(
                "func lateWhen() {}\n// A guard must come first.\n", encoding="utf-8")
            errors = []
            checker["check_source_anchors"](directory, language, errors)
            return errors

    def test_present_symbols_and_phrases_pass(self):
        self.assertEqual(self.anchor_errors(["Reader.swift#lateWhen", "Reader.swift#guard must come", "Reader.swift"]), [])

    def test_missing_files_symbols_and_partial_words_are_rejected(self):
        errors = self.anchor_errors(["Gone.swift#lateWhen", "Reader.swift#parseLeaf", "Reader.swift#late"])
        self.assertEqual(errors, [
            "language case T02: source Gone.swift#lateWhen: file does not exist",
            "language case T02: source Reader.swift#parseLeaf: 'parseLeaf' does not appear in the file",
            "language case T02: source Reader.swift#late: 'late' does not appear in the file",
        ])


if __name__ == "__main__":
    unittest.main()
