#!/usr/bin/env python3
"""Challenge the build supervisor with scripted hosts. Runs no build and no checker."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SUPERVISOR = Path(__file__).with_name("run-ticket-office-build-check.py")

# Answers with the evidence a completed exact search of the repaired office would return.
HOST = """#!{python}
import json, sys
request = json.load(sys.stdin)
expected = request["expectation"]
output = {{
    "source": "fresh", "severity": "success",
    "receipt": {{
        "schemaVersion": 1, "exactIssues": [], "propertyLocations": {{}}, "startingPopulationDigest": "a" * 64,
        "summary": "Selected checks held",
        "origin": {{"runID": request.get("runID", "unbound"), "toolVersions": request["toolVersions"], "startedAt": 0}},
        "properties": {{request["property"]: {{"expected": expected, "observed": expected}}}},
        "request": {{
            "name": request["property"], "model": "TicketOffice", "scenario": "ticket-office",
            "compilationIdentity": "identity", "properties": {{request["property"]: expected}},
            "configuration": [{{"name": "reserveFirst",
                                "value": {{"version": 1, "tag": "bool", "value": request["reserveFirst"]}}}}],
            "stateComparison": request["comparison"], "maximumStates": request["maximumStates"],
            "timeoutSeconds": request["timeoutSeconds"]}},
        "scope": {{
            "stop": "exhausted", "identity": "fullSnapshot", "comparison": request["comparison"],
            "behavior": "specification", "startingSelection": "configuredCandidates",
            "enumeratesAllInitialStates": True, "startingCandidates": 1, "maximumStates": request["maximumStates"],
            "fairnessResolution": "resolved",
            "traversal": {{
                "identity": "fullSnapshot", "comparison": request["comparison"], "initialIdentities": 1,
                "distinctStates": 5, "retainedTransitions": 6, "excludedInitial": 0, "excludedSuccessors": 0,
                "excludedActions": 0, "excludedFrozen": 0, "dependsOnTraversal": False}}}}}}}}
receipt = output["receipt"]
{change}
print(json.dumps(output))
"""


class SupervisorTests(unittest.TestCase):
    def supervise(self, change="", *flags):
        with tempfile.TemporaryDirectory() as directory:
            host = Path(directory) / "host"
            host.write_text(HOST.format(python=sys.executable, change=change), encoding="utf-8")
            host.chmod(0o700)
            return subprocess.run([sys.executable, str(SUPERVISOR), "--host", str(host), "--tool-version", "swift=test",
                                   "--policy", "strict", *flags], capture_output=True, text=True, check=False)

    def assertRejected(self, change, message):
        result = self.supervise(change)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertRegex(result.stderr, rf"error: .*{message}")
        self.assertEqual(result.stdout, "")

    def test_accepts_complete_evidence_for_this_invocation(self):
        result = self.supervise()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["severity"], "success")

    def test_rejects_fresh_evidence_from_an_earlier_invocation(self):
        self.assertRejected('receipt["origin"]["runID"] = "an earlier run"', "another run")

    def test_rejects_a_bounded_search_reported_as_success(self):
        self.assertRejected('receipt["scope"]["stop"] = "stateLimit"', "disposition")

    def test_rejects_an_undetermined_property_reported_as_success(self):
        self.assertRejected('del receipt["properties"]["oneSeat"]["observed"]', "disposition")

    def test_rejects_a_missing_requested_property(self):
        self.assertRejected('receipt["properties"] = {}', "incomplete or inconsistent scope")

    def test_rejects_reuse_that_was_not_enabled(self):
        self.assertRejected('output["source"] = "reused"', "unexpected reused")

    def test_rejects_a_host_that_stops_before_reporting(self):
        for ending in ("sys.exit(0)", "import os, signal; os.kill(os.getpid(), signal.SIGTERM)", "sys.exit(3)"):
            with self.subTest(ending):
                self.assertNotEqual(self.supervise(ending).returncode, 0)


if __name__ == "__main__":
    unittest.main()
