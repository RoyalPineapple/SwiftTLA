"""Regression cases for importing Swift Testing results into the construct ledger."""

import json
from pathlib import Path
import runpy
import tempfile
import unittest

check = runpy.run_path(str(Path(__file__).with_name("check-construct-ledger.py")))["check"]


class ConsoleResultsTests(unittest.TestCase):
    def check_results(self, sources, log, references):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative, content in sources.items():
                source = root / relative
                source.parent.mkdir(parents=True, exist_ok=True)
                source.write_text(content, encoding="utf-8")
            (root / "log").write_text(log, encoding="utf-8")
            (root / "ledger.json").write_text(json.dumps({
                "schemaVersion": 1,
                "description": "Regression",
                "constructs": [{
                    "id": "test", "title": "test", "state": "closed", "open": "",
                    "tests": [
                        {"file": file, "suite": suite, "test": test}
                        for file, suite, test in references
                    ],
                    "layers": ["ledger-tests"],
                }],
            }), encoding="utf-8")
            errors, _, reports, _ = check(directory, "ledger.json", [str(root / "log")])
        return errors, reports[0].passed

    def test_mac_parallel_reports_are_attributed_by_unique_test_names(self):
        sources = {
            "Tests/First.swift": 'struct First { @Test("left result") func first() {} }',
            "Tests/Second.swift": "struct Second { @Test func second(value: Int) {} }",
        }
        log = """􀟈  Suite First started.
􀟈  Suite Second started.
􀟈  Test "left result" started.
􀟈  Test second(value:) started.
􁁛  Test "left result" passed after 0.001 seconds.
􁁛  Suite First passed after 0.001 seconds.
􀟈  Test case passing 1 argument value → 2 to second(value:) started.
􁁛  Test second(value:) with 2 test cases passed after 0.002 seconds.
􁁛  Suite Second passed after 0.003 seconds.
􁁛  Test run with 2 tests in 2 suites passed after 0.004 seconds.
"""
        errors, passed = self.check_results(
            sources, log, [("Tests/First.swift", "First", "first"), ("Tests/Second.swift", "Second", "second")]
        )
        self.assertEqual(errors, [])
        self.assertEqual(passed, 2)

    def test_same_display_name_in_an_unlisted_suite_cannot_supply_a_pass(self):
        sources = {
            "Tests/First.swift": 'struct First { @Test("repeated") func first() {} }',
            "Ports/Tests/Second.swift": 'struct Second { @Test("repeated") func second() {} }',
        }
        log = """◇ Suite Second started.
◇ Test "repeated" started.
✔ Test "repeated" passed.
✔ Suite Second passed.
"""
        errors, passed = self.check_results(sources, log, [("Tests/First.swift", "First", "first")])
        self.assertEqual(passed, 0)
        self.assertTrue(any("ambiguous" in error for error in errors))

    def test_repeated_or_incomplete_events_are_not_passes(self):
        sources = {"Tests/First.swift": "struct First { @Test func first() {} }"}
        reference = [("Tests/First.swift", "First", "first")]
        for log in [
            "◇ Test first() started.\n◇ Test first() started.\n✔ Test first() passed.\n",
            "✔ Test first() passed.\n",
            "◇ Test first() started.\n",
            "◇ Test first() started.\n􀙟  Test first() skipped.\n",
            "◇ Test first() started.\n✘ Test first() failed after 0.001 seconds.\n",
        ]:
            with self.subTest(log=log):
                errors, passed = self.check_results(sources, log, reference)
                self.assertEqual(passed, 0)
                self.assertTrue(errors)


if __name__ == "__main__":
    unittest.main()
