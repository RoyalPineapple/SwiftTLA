#!/usr/bin/env python3
"""Mutation controls for native v3/v4 profile, report and writer envelopes."""

import contextlib
import gzip
import hashlib
import io
import json
from pathlib import Path
import runpy
import struct
import tempfile
import unittest
from unittest.mock import patch


script = Path(__file__).with_name("native-validation-profile.py")
profile_tool = runpy.run_path(str(script))
case_id = "ewd840-0"


def native_graph(*, case=case_id, states=2):
    def field(value):
        return struct.pack(">I", len(value)) + value

    body = bytearray(b"STLAGRF2\x02" + field(case.encode()) + field(b""))
    body.extend(b"\x01" + struct.pack(">I", 0) + field(b"advance") + field(b""))
    for state in range(states):
        key = b"STLASV01" + struct.pack(">I", 1) + field(b"x") + b"\x01" + field(struct.pack(">q", state))
        body.extend(struct.pack(">BQB", 2, state, state == 0) + field(key))
    for source in range(states - 1):
        body.extend(struct.pack(">BQIQ", 3, source, 0, source + 1))
    footer = struct.pack(">B8QB", 255, states, 1, states - 1, 0, 0, 0, 0, 0, 0)
    return bytes(body) + footer + hashlib.sha256(body).digest()


class NativeValidationProfileTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.profile = {
            "schema": "swifttla.native-validation-profile.v3", "caseID": case_id,
            "elapsedSeconds": 3, "explorationSeconds": 2,
            "successorSeconds": 1, "invariantSeconds": 0.1, "reachabilitySeconds": 0.0,
            "constraintSeconds": 0.15, "seenLookupSeconds": 0.2, "seenHashSeconds": 0.1,
            "seenProbeSeconds": 0.1, "seenInsertSeconds": 0.1, "configurationSeconds": 0.05,
            "eventSeconds": 0.3, "estimatedTypedProjectionSeconds": 0.05,
            "estimatedCanonicalEncodingSeconds": 0.05, "estimatedStateWriteSeconds": 0.1,
            "estimatedEdgeWriteSeconds": 0.05, "successorCalls": 2, "stateEvents": 2,
            "edgeEvents": 1, "sampledStates": 1, "sampledEdges": 1,
        }
        self.report = {
            "schema": "swifttla.native-validation-report", "scenario": "Published",
            "maximumStates": 2, "graphComplete": True, "initialStates": 1,
            "states": 2, "edges": 1, "properties": {}, "deadlockSelected": False,
        }
        self.graph = self.root / "machine.bin.gz"
        self.graph.write_bytes(gzip.compress(native_graph()))
        self.profile_path = self.root / "machine.bin.profile.json"
        self.report_path = self.root / "report.json"
        self.receipt = self.root / "tlc-process.json"
        self.receipt.write_text(json.dumps({"caseID": case_id, "timeout": 1800}), encoding="utf-8")

    def run_cli(self, *args, failure=None):
        self.profile_path.write_text(json.dumps(self.profile), encoding="utf-8")
        self.report_path.write_text(json.dumps(self.report), encoding="utf-8")
        stdout, stderr = io.StringIO(), io.StringIO()
        argv = [str(script), str(self.profile_path), *map(str, args)]
        with patch("sys.argv", argv), contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            if failure is not None:
                with self.assertRaises(SystemExit) as exit_status:
                    profile_tool["main"]()
                self.assertEqual(exit_status.exception.code, 2)
                self.assertIn(failure, stderr.getvalue())
                self.assertEqual(stdout.getvalue(), "")
                return None
            profile_tool["main"]()
        return json.loads(stdout.getvalue())

    def test_v3_and_v4_match_the_envelope_report_and_process_budget(self):
        for version in (3, 4):
            self.profile["schema"] = f"swifttla.native-validation-profile.v{version}"
            with self.subTest(version=version):
                result = self.run_cli("--report", self.report_path, "--process-receipt", self.receipt,
                                      "--job-limit-seconds", 3900)
                self.assertEqual(result["caseID"], case_id)
                self.assertTrue(result["graphComplete"])
                self.assertEqual(result["graphBytes"], self.graph.stat().st_size)
                self.assertEqual(result["otherEvidenceSeconds"], 1)
                self.assertEqual(result["measuredPhaseSeconds"]["seenLookupSeconds"], 0.2)
                self.assertEqual(result["estimatedEventPhaseSeconds"]["estimatedCanonicalEncodingSeconds"], 0.05)
                self.assertEqual(result["tlcProcessTimeoutSeconds"], 1800)
                self.assertEqual(result["hostedJobLimitSeconds"], 3900)

    def test_timing_and_sampling_corruptions_leave_no_summary(self):
        cases = [
            ("successorSeconds", True, "nonnegative finite number"),
            ("eventSeconds", float("nan"), "nonnegative finite number"),
            ("constraintSeconds", -1, "nonnegative finite number"),
            ("configurationSeconds", 10 ** 400, "nonnegative finite number"),
            ("explorationSeconds", 4, "exceeds its enclosing duration"),
            ("eventSeconds", 2.5, "exceeds its enclosing duration"),
            ("seenHashSeconds", 0.15, "seen lookup does not equal hash plus probe"),
            ("sampledStates", 2, "event, expansion or sampling counts do not match"),
            ("successorCalls", 3, "event, expansion or sampling counts do not match"),
        ]
        original = self.profile.copy()
        for field, value, reason in cases:
            self.profile = {**original, field: value}
            with self.subTest(field=field, value=value):
                self.run_cli(failure=reason)
        self.profile = {**original, "edgeEvents": 0, "sampledEdges": 0}
        self.run_cli(failure="event estimates require sampled events")

    def test_estimates_can_exceed_elapsed_without_becoming_measured(self):
        self.profile["estimatedStateWriteSeconds"] = 5
        result = self.run_cli()
        self.assertEqual(result["estimatedEventPhaseSeconds"]["estimatedStateWriteSeconds"], 5)
        self.assertNotIn("estimatedStateWriteSeconds", result["measuredPhaseSeconds"])
        self.assertIsNone(result["graphComplete"])

    def test_graph_bytes_must_match_case_and_profile_counts(self):
        original = native_graph()
        for payload, reason in [
            (native_graph(case="ewd841-0"), "header does not match the profile case"),
            (native_graph(states=3), "different case or event counts"),
            (original[:-1] + bytes([original[-1] ^ 1]), "invalid native graph footer"),
        ]:
            with self.subTest(reason=reason):
                self.graph.write_bytes(gzip.compress(payload))
                self.run_cli("--graph", self.graph, failure=reason)

    def test_report_and_expansion_must_agree_with_the_completed_graph(self):
        original = self.report.copy()
        for field, value, reason in [
            ("initialStates", 2, "different state or edge counts"),
            ("graphComplete", False, "different completion evidence"),
            ("maximumStates", 1, "exceeds the report's state budget"),
        ]:
            self.report = {**original, field: value}
            with self.subTest(field=field):
                self.run_cli("--report", self.report_path, failure=reason)
        self.report = original
        self.profile["successorCalls"] = 1
        self.run_cli("--graph", self.graph, failure="one expansion per state")

    def test_report_without_an_embedded_case_requires_its_sibling_graph(self):
        external = self.root / "external"
        external.mkdir()
        unrelated_graph = external / self.graph.name
        unrelated_graph.write_bytes(self.graph.read_bytes())
        self.run_cli("--report", self.report_path, "--graph", unrelated_graph,
                     failure="graph and report must be from the same directory")

    def test_process_receipts_are_case_specific_and_limits_positive(self):
        self.receipt.write_text(json.dumps({"caseID": "other", "timeout": 1800}), encoding="utf-8")
        self.run_cli("--process-receipt", self.receipt, failure="identifies a different case")
        self.receipt.write_text(json.dumps({"caseID": case_id, "timeout": 0}), encoding="utf-8")
        self.run_cli("--process-receipt", self.receipt, failure="TLC process timeout must be positive")
        self.run_cli("--job-limit-seconds", 0, failure="hosted job limit must be positive")


if __name__ == "__main__":
    unittest.main()
