#!/usr/bin/env python3
"""Verify graph restoration checks with the same CLI used by both workflows."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class RestoreGraphTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        self.oracle = root / "oracle"
        self.generated = root / "generated"
        self.graph = self.oracle / "tlc-graph"
        self.graph.mkdir(parents=True)
        self.generated.mkdir()
        (self.graph / "graph-events.bin.gz").write_bytes(b"first graph")
        for directory in (self.graph, self.generated):
            (directory / "tlc-process.json").write_bytes(b"first receipt")
        self.report = dict(schema="swifttla.generated-tlc-oracle", caseID="clock", graphComplete=True,
                           capture=dict(graphSHA256=hashlib.sha256(b"first graph").hexdigest(),
                                        processSHA256=hashlib.sha256(b"first receipt").hexdigest()))
        self.write_reports()

    def write_reports(self):
        for directory in (self.oracle, self.generated):
            (directory / "oracle.json").write_text(json.dumps(self.report))

    def verify(self, error=None, *, comparison=True):
        command = [sys.executable, Path(__file__).with_name("validation-provenance.py"),
                   "verify-graph", "clock", self.oracle]
        if comparison:
            command.append(self.generated)
        result = subprocess.run(command, capture_output=True, text=True)
        if error is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)

    def test_missing_graph_with_complete_receipt(self):
        self.verify()
        (self.graph / "graph-events.bin.gz").unlink()
        self.verify("expected regular graph-events.bin.gz")
        self.verify("expected regular graph-events.bin.gz", comparison=False)

    def test_malformed_oracle_receipt(self):
        self.verify()
        (self.oracle / "oracle.json").write_text("{")
        self.verify("JSONDecodeError")
        self.verify("JSONDecodeError", comparison=False)

    def test_graph_substitution(self):
        self.verify()
        self.verify(comparison=False)
        (self.graph / "graph-events.bin.gz").write_bytes(b"second graph")
        self.verify("digest differs for graph-events.bin.gz")
        self.verify("digest differs for graph-events.bin.gz", comparison=False)

    def test_changed_process_in_either_artifact(self):
        (self.generated / "tlc-process.json").write_bytes(b"second receipt")
        self.verify("another TLC process")
        (self.graph / "tlc-process.json").write_bytes(b"second receipt")
        self.verify("digest differs for tlc-process.json")

    def test_identical_manifests_are_insufficient(self):
        del self.report["capture"]
        self.write_reports()
        self.verify("no capture digests")
        self.report["graphComplete"] = False
        self.write_reports()
        self.verify("wrong or incomplete")


if __name__ == "__main__":
    unittest.main()
