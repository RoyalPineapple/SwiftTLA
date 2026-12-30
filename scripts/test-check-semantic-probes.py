#!/usr/bin/env python3
"""Mutation checks for the ordinary pinned-TLC evidence gate."""
import contextlib
import io
from pathlib import Path
import runpy
import re
import json
import tempfile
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



class SupplementalReceiptTests(unittest.TestCase):
    def test_exact_supplemental_observations(self):
        extra = list(probes["supplemental_receipts"]())
        self.assertEqual(len(extra), len(set(extra)))
        self.assertTrue(set(extra).isdisjoint(receipts))
        validate = probes["check_supplemental_receipts"]
        with contextlib.redirect_stdout(io.StringIO()):
            validate("\n".join(reversed(extra)))
            for index, receipt in enumerate(extra):
                for invalid in (extra[:index] + extra[index + 1:], [*extra, receipt]):
                    with self.subTest(receipt=receipt), self.assertRaises(ValueError):
                        validate("\n".join(invalid))
            for unexpected in [receipts[0], "Semantic probe · unknown · TLC=completed",
                               "Camera discard check · corrupt=maybe · TLC=completed"]:
                with self.assertRaises(ValueError):
                    validate("\n".join([*extra, unexpected]))
            with self.assertRaises(ValueError):
                validate("\n".join([*extra[1:], extra[-1]]))


class PartitionEvidenceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.native = Path(temp.name) / "native.log"
        self.tlc = Path(temp.name) / "tlc.log"
        # Synthetic verdicts exercise receipt structure, independent of graph semantics.
        self.live = []
        for part in range(16):
            rows = [f"{i}:1:{i % 2}" for i in range(256 * part, 256 * (part + 1))]
            self.live.append(f"Liveness rows {part} " + ",".join(rows))
        # Decode an INSTANCE ordinal from its fastest-changing field (budget) up.
        self.batches = []
        for size in (1, 2):
            masks = 1 << size
            for edges in range(masks ** size):
                for start in range(0, masks, 2):
                    rows = []
                    for ordinal in range(4 * size * masks * masks):
                        index, budget = divmod(ordinal, size)
                        index, deadlock = divmod(index, 2)
                        index, goal = divmod(index, masks)
                        offset, bad = divmod(index, masks)
                        rows.append(f"{size}.{edges}.{start + offset}.{bad}.{goal}.{deadlock}.{budget + 1}.0")
                    states = 100 + len(self.batches)
                    self.batches.append(f"checker-{size}-{edges}-{start} {states} " + ",".join(rows))

    def reconcile(self, native=None, tlc=None, live=None):
        self.native.write_text("\n".join([
            *(f"Checker batch native {b}" for b in (self.batches if native is None else native)),
        ]))
        self.tlc.write_text("\n".join(f"Checker batch tlc {b}" for b in (self.batches if tlc is None else tlc)))
        with contextlib.redirect_stdout(io.StringIO()):
            probes["liveness_rows"](self.live if live is None else live)
            probes["reconcile"](self.native, self.tlc)

    def test_completion_order_is_independent_of_instance_order(self):
        self.reconcile(tlc=reversed(self.batches), live=reversed(self.live))
        with contextlib.redirect_stdout(io.StringIO()):
            probes["reconcile"](self.native)

    def test_missing_and_repeated_batches(self):
        for lane in ("native", "tlc"):
            for changed in (self.batches[1:], self.batches + [self.batches[-1]]):
                with self.subTest(lane=lane, count=len(changed)), self.assertRaises(ValueError):
                    self.reconcile(**{lane: changed})

    def test_missing_row_or_wrong_input_even_when_both_lanes_agree(self):
        for index in (0, 33):
            batch, states, payload = self.batches[index].split()
            rows = payload.split(",")
            withheld = rows[-1][:-1] + "1"
            for mutation, altered in (
                ("missing", rows[:-1]),
                ("duplicate", rows[:-1] + [rows[0]]),
                ("order", [rows[1], rows[0], *rows[2:]]),
                ("withheld", rows[:-1] + [withheld]),
            ):
                changed = self.batches.copy()
                changed[index] = f"{batch} {states} " + ",".join(altered)
                with self.subTest(batch=batch, mutation=mutation), self.assertRaises(ValueError):
                    self.reconcile(native=changed, tlc=changed)

    def test_equal_grand_total_does_not_establish_parity(self):
        changed = self.batches.copy()
        changed[0] = changed[0].replace(" 100 ", " 101 ")
        changed[1] = changed[1].replace(" 101 ", " 100 ")
        with self.assertRaisesRegex(ValueError, "checker-1-0-0"):
            self.reconcile(tlc=changed)

    def test_wrong_scope(self):
        self.reconcile()
        for path, owner, other in [(self.native, "native", "tlc"), (self.tlc, "tlc", "native")]:
            log = path.read_text()
            path.write_text(log.replace(f"Checker batch {owner} ", f"Checker batch {other} ", 1))
            with self.subTest(owner=owner), self.assertRaises(ValueError):
                probes["reconcile"](self.native, self.tlc)
            path.write_text(log)

    def test_native_sweeps_run_in_temporal_job_only(self):
        self.reconcile()
        for row in (self.live[0], self.native.read_text().splitlines()[0]):
            with self.subTest(row=row), self.assertRaisesRegex(ValueError, "repeated"):
                probes["check_ordinary"]([row])
        self.tlc.write_text(self.tlc.read_text() + "\n" + self.live[0])
        with self.assertRaisesRegex(ValueError, "repeated"):
            probes["reconcile"](self.native, self.tlc)

    def test_liveness_partition_and_exact_keys(self):
        head = self.live[0]
        for line in (head.rsplit(",", 1)[0], head.replace("1:1:1,", "0:1:1,", 1),
                     head.replace("0:1:0,", "0:0:0,", 1), head.replace("0:1:0,", "0:1:2,", 1)):
            with self.subTest(start=line[:32]), self.assertRaises(ValueError):
                self.reconcile(live=[line, *self.live[1:]])
        for changed in (self.live[1:], [self.live[0], self.live[0], *self.live[2:]]):
            with self.assertRaises(ValueError):
                self.reconcile(live=changed)


class SupplementSelectionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.native = Path(temp.name) / "ordinary"
        self.tlc = Path(temp.name) / "tlc"
        self.native.mkdir()
        self.tlc.mkdir()
        self.serial = "SystemSchedulingModelTests/tlcChecksTheClaims"
        self.checker = "CheckerSelfCheckTests/comparesSmallGraphs"
        self.pinned = {test for test, _ in cases}
        self.product, self.gate = probes["PRODUCTS"]
        self.remaining = "CheckerTerminationTLCTests/negativeControls"
        self.extension = "CheckedOutputTLCTests/newExtension"
        self.write(self.native, self.product, ["NativeTests/count"],
                   [self.remaining, self.serial, self.checker, "OneStepBodyTests/compiledActionGrowth",
                    "EmitterGapBenchmarkTests/initialArrays", "ExternalFeatureCostTests/sample"])
        self.write(self.native, self.gate, [], [self.extension])
        self.write(self.tlc, self.product, [self.remaining])
        self.write(self.tlc, self.gate, [self.extension])
        self.write(self.tlc, "scheduling", [self.serial, self.checker])

    def write(self, folder, product, ran, skipped=()):
        module = self.product if product == "scheduling" else product.removeprefix("semantic-")
        records = []
        def emit(record_kind, **payload):
            records.append(json.dumps(dict(kind=record_kind, version=0, payload=payload)))
        emit("event", kind="runStarted")
        for method in [*ran, *skipped]:
            test = f"{module}.{method}(arg:)/Extension.swift:8:2"
            emit("test", kind="function", id=test, isParameterized=True,
                 _testCases=[{"id": "first"}, {"id": "second"}])
            if method in skipped:
                emit("event", kind="testSkipped", testID=test)
            else:
                emit("event", kind="testStarted", testID=test)
                for case in ["first", "second"]:
                    emit("event", kind="testCaseStarted", testID=test, _testCase={"id": case})
                    emit("event", kind="testCaseEnded", testID=test, _testCase={"id": case})
                emit("event", kind="testEnded", testID=test)
        emit("event", kind="runEnded", messages=[{"symbol": "pass",
             "text": f"Test run with {len(ran) + len(skipped)} tests passed after 1 second."}])
        (folder / f"{product}.jsonl").write_text("\n".join(records) + "\n")

    def test_mandatory_methods_belong_to_one_product(self):
        suites = probes["GATE_SUITES"]
        gate = sorted(test for test in self.pinned if test.split("/")[0] in suites)
        ordinary = sorted(self.pinned - set(gate))
        self.write(self.native, f"semantic-{self.gate}", gate)
        for ran, skipped in [(ordinary[:-1], []), (ordinary[:-1], [ordinary[-1]]),
                             ([*ordinary, self.remaining], []), ([*ordinary, gate[0]], [])]:
            self.write(self.native, f"semantic-{self.product}", ran, skipped)
            with self.assertRaises(ValueError):
                probes["mandatory_methods"](self.native)
        self.write(self.native, f"semantic-{self.product}", ordinary)
        with contextlib.redirect_stdout(io.StringIO()):
            probes["mandatory_methods"](self.native)

    def test_fresh_gate_suite_owners(self):
        for suite in ("CheckedOutputTLCTests", "CompositionShapeTLCTests", "LinkedCopiesTLCTests"):
            self.assertIn(suite, probes["GATE_SUITES"])

    def test_known_issue_requires_recorded_native_evidence(self):
        path = self.native / f"{self.product}.jsonl"
        full = path.read_text().splitlines()
        test = json.loads(full[1])["payload"]["id"]
        event = json.dumps(dict(kind="event", version=0,
                                payload=dict(kind="issueRecorded", testID=test, issue={"isKnown": True})))
        summary = full[-1].replace('"pass"', '"passWithKnownIssue"')
        path.write_text("\n".join([*full[:3], event, *full[3:-1], summary]))
        probes["observed"](path, native=True)
        with self.assertRaises(ValueError):
            probes["observed"](path)
        for mutation in [[], [event.replace("true", "false")], [event.replace(test, "Other/test")]]:
            path.write_text("\n".join([*full[:3], *mutation, *full[3:-1], summary]))
            with self.assertRaises(ValueError):
                probes["observed"](path, native=True)

    def test_isolates_inherited_methods_and_serial(self):
        pattern = re.compile(probes["supplement"](self.native))
        for test in [self.remaining, self.extension]:
            self.assertTrue(pattern.search(f"SwiftTLATests.{test}(arg:)"))
        self.assertEqual(probes["SERIAL_TLC"], {self.serial, self.checker})
        for test in [*self.pinned, self.serial, self.checker, "LinkedRunTests/start", "ConcurrentNativeCheckTests/cancel",
                     "EmitterGapBenchmarkTests/initialArrays", "OneStepBodyTests/compiledActionGrowth",
                     "ExternalFeatureCostTests/sample", self.remaining + "Other"]:
            self.assertFalse(pattern.search(f"SwiftTLATests.{test}()"))
        with contextlib.redirect_stdout(io.StringIO()):
            probes["supplement"](self.native, self.tlc)

    def test_serial_tlc_owns_both_methods_once(self):
        for ran, skipped in [([self.serial], []), ([self.checker], []), ([self.serial], [self.checker]),
                             ([self.serial, self.checker, self.remaining], [])]:
            self.write(self.tlc, "scheduling", ran, skipped)
            with self.assertRaises(ValueError):
                probes["supplement"](self.native, self.tlc)
        self.write(self.native, self.product, [self.checker], [self.serial, self.remaining])
        with self.assertRaises(ValueError):
            probes["supplement"](self.native)

    def test_supplement_needs_each_method_once(self):
        for ran, skipped in [([], []), ([self.remaining] * 2, []), ([], [self.remaining]),
                             ([self.remaining, next(iter(self.pinned))], []),
                             ([self.remaining, self.serial], []), ([self.remaining, self.checker], []),
                             ([self.remaining, "Other/test"], [])]:
            self.write(self.tlc, self.product, ran, skipped)
            with self.assertRaises(ValueError):
                probes["supplement"](self.native, self.tlc)

    def test_method_events_must_match_discovery(self):
        path = self.native / f"{self.product}.jsonl"
        full = path.read_text().splitlines()
        for fragment in [[line for line in full if self.remaining not in line or "function" not in line],
                         [line for line in full if self.remaining not in line],
                         [*full[:-1], next(row for row in full if "testSkipped" in row).replace(self.remaining, "Other/method"), *full[-1:]]]:
            path.write_text("\n".join(fragment))
            with self.assertRaises(ValueError):
                probes["supplement"](self.native)

    def test_client_products_must_each_finish_once(self):
        first = (self.tlc / f"{self.product}.jsonl").read_text()
        second = (self.tlc / f"{self.gate}.jsonl").read_text()
        path = self.tlc / "client.jsonl"
        path.write_text(first + second)
        with self.assertRaises(ValueError):
            probes["observed"](path, native=True)
        for text in [first + second, second + first]:
            path.write_text(text)
            ran, skipped = probes["observed"](path, native=True, multiple_products=True)
            self.assertFalse(skipped)
            self.assertEqual({probes["selector"](t) for t in ran}, {self.remaining, self.extension})
        for text in [first + first, first + second.replace('"pass"', '"fail"'),
                     first + second[:second.rfind('\n', 0, -1)], ""]:
            path.write_text(text)
            with self.assertRaises(ValueError):
                probes["observed"](path, native=True, multiple_products=True)

    def test_incomplete_or_failed_stream(self):
        path = self.tlc / f"{self.product}.jsonl"
        full = path.read_text().splitlines()
        for fragment in [[line for line in full if "second" not in line or "testCase" not in line or "function" in line],
                         full[:4] + full[3:5] + full[4:], full[:-1], full[:-2] + full[-1:],
                         [line for line in full if "testCaseEnded" not in line],
                         [line.replace('"pass"', '"fail"') for line in full]]:
            path.write_text("\n".join(fragment))
            with self.assertRaises(ValueError):
                probes["supplement"](self.native, self.tlc)


if __name__ == "__main__":
    unittest.main()
