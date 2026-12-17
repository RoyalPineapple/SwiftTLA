"""Decision controls for the state comparison benchmark. Every measurement here is made up."""

import contextlib
import copy
import hashlib
import io
import json
from pathlib import Path
import runpy
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


script = Path(__file__).with_name("state-comparison-benchmark.py")
tool = runpy.run_path(str(script))
decide = tool["decide"]


def case(time=(1000, 1000), memory=(100_000_000, 100_000_000), samples=5, view=False):
    """One made-up case. Each pair is fingerprint64, then exact. A view always compares exactly."""
    used = {"fingerprint64": "exact" if view else "fingerprint64", "exact": "exact"}
    outcome = {"identity": "view" if view else "full-snapshot", "verdicts": "TypeOK=satisfied", "states": 3, "edges": 2}
    runs = [{"mode": mode, "warmup": index == 0, "comparison": used[mode], "searchMilliseconds": time[position],
             "peakResidentBytes": memory[position], "outcome": dict(outcome)}
            for index in range(samples + 1) for position, mode in enumerate(("fingerprint64", "exact"))]
    graph = {"report": {"states": 3, "edges": 2, "graphComplete": True},
             "graph": {"states": 3, "initialStates": 1, "edges": 2, "digest": "00"}}
    return {"samples": runs, "graphs": {mode: {"comparison": used[mode], **copy.deepcopy(graph)}
                                        for mode in ("fingerprint64", "exact")}}


def measurement(system):
    return {"schema": "swifttla.state-comparison-benchmark.v1", "revision": "abc", "host": {"system": system},
            "cases": {name: case(view=name == "nano-medium") for name in ("hour-clock", "binary-search", "token-ring", "bakery", "nano-medium")}}


class DecisionTests(unittest.TestCase):
    def setUp(self):
        self.mac, self.linux = measurement("Darwin"), measurement("Linux")

    def result(self):
        return decide([self.mac, self.linux])

    def assert_refused(self, text):
        result = self.result()
        self.assertEqual(result["decision"], "refused")
        self.assertTrue(any(text in reason for reason in result["refusals"]), result["refusals"])

    def test_equal_costs_choose_exact(self):
        result = self.result()
        self.assertEqual((result["decision"], result["refusals"], result["overLimit"]), ("exact", [], []))
        self.assertEqual(result["maximumRatio"], 1.2)

    def test_exactly_the_limit_is_within_it(self):
        self.mac["cases"]["bakery"] = case(time=(1000, 1200), memory=(100_000_000, 120_000_000))
        self.assertEqual(self.result()["decision"], "exact")

    def test_just_over_the_limit_keeps_fingerprints(self):
        for costs, name in (({"time": (1000, 1201)}, "searchMilliseconds"),
                            ({"memory": (100_000_000, 120_000_001)}, "peakResidentBytes")):
            with self.subTest(name):
                self.linux["cases"]["bakery"] = case(**costs)
                result = self.result()
                self.assertEqual(result["decision"], "fingerprint64")
                self.assertEqual(result["overLimit"], [f"Linux bakery: {name}"])

    def test_the_median_and_not_the_warmup_decides(self):
        runs = self.mac["cases"]["token-ring"]["samples"]
        exact = [run for run in runs if run["mode"] == "exact"]
        exact[0]["searchMilliseconds"] = exact[1]["searchMilliseconds"] = exact[2]["searchMilliseconds"] = 90_000
        self.assertEqual(self.result()["decision"], "exact")
        exact[3]["searchMilliseconds"] = 90_000
        self.assertEqual(self.result()["decision"], "fingerprint64")

    def test_hour_clock_is_a_correctness_control_only(self):
        self.mac["cases"]["hour-clock"] = case(time=(0, 50), memory=(1, 9))
        self.assertEqual(self.result()["decision"], "exact")
        self.mac["cases"]["hour-clock"]["graphs"]["exact"]["graph"]["digest"] = "01"
        self.assert_refused("Darwin hour-clock: labeled graphs differ")

    def test_a_view_case_is_a_correctness_control_only(self):
        self.mac["cases"]["nano-medium"] = case(time=(1000, 9000), memory=(1, 9), view=True)
        self.assertEqual(self.result()["decision"], "exact")

        def fingerprints(record): record["samples"][2]["comparison"] = "fingerprint64"
        def snapshot(record): record["samples"][2]["outcome"]["identity"] = "full-snapshot"
        def verdict(record): record["samples"][2]["outcome"]["verdicts"] = "TypeOK=violated"
        def graph(record): record["graphs"]["exact"]["graph"]["digest"] = "01"
        def graph_mode(record): record["graphs"]["fingerprint64"]["comparison"] = "fingerprint64"
        for damage, text in ((fingerprints, "different state comparison"), (snapshot, "different state comparison"),
                             (verdict, "outcomes differ"), (graph, "labeled graphs differ"),
                             (graph_mode, "graph used a different state comparison")):
            with self.subTest(damage.__name__):
                self.mac = measurement("Darwin")
                damage(self.mac["cases"]["nano-medium"])
                self.assert_refused("Darwin nano-medium: ")
                self.assert_refused(text)

    def test_missing_data_refuses(self):
        def drop_pair(cases): del cases["bakery"]["samples"][-2:]
        def drop_one(cases): del cases["bakery"]["samples"][-1]
        def drop_case(cases): del cases["bakery"]
        def drop_time(cases): del cases["bakery"]["samples"][4]["searchMilliseconds"]
        def drop_memory(cases): cases["bakery"]["samples"][4]["peakResidentBytes"] = 0
        def drop_warmups(cases): del cases["bakery"]["samples"][:2]
        def drop_graph(cases): del cases["bakery"]["graphs"]["exact"]
        def fail_run(cases): cases["bakery"]["samples"][5]["failure"] = "exceeded 1800 s"
        def no_samples(cases): cases["bakery"] = {}
        for damage, text in ((drop_pair, "fewer than 5 samples"), (drop_one, "exact has fewer than 5 samples"),
                             (drop_case, "the case is missing"), (drop_time, "no complete measurement"),
                             (drop_memory, "no complete measurement"), (drop_warmups, "needs one warm-up"),
                             (drop_graph, "exact has no complete labeled graph"), (fail_run, "exceeded 1800 s"),
                             (no_samples, "samples are missing")):
            with self.subTest(damage.__name__):
                self.linux = measurement("Linux")
                damage(self.linux["cases"])
                self.assert_refused("Linux bakery: ")
                self.assert_refused(text)

    def test_a_missing_measurement_outranks_a_cost_miss(self):
        self.mac["cases"]["bakery"] = case(time=(1000, 9000))
        del self.linux["cases"]["token-ring"]
        self.assert_refused("Linux token-ring: the case is missing")

    def test_differences_refuse(self):
        def verdict(record): record["samples"][3]["outcome"]["verdicts"] = "TypeOK=violated"
        def states(record): record["samples"][3]["outcome"]["states"] = 2
        def downgrade(record): record["samples"][3]["comparison"] = "fingerprint64"
        def projected(record): record["samples"][3]["outcome"]["identity"] = "view"
        def graph(record): record["graphs"]["exact"]["graph"]["digest"] = "01"
        def report(record): record["graphs"]["exact"]["report"]["graphComplete"] = False
        def order(record): record["samples"][2:4] = reversed(record["samples"][2:4])
        for damage, text in ((verdict, "outcomes differ"), (states, "outcomes differ"),
                             (downgrade, "different state comparison"), (projected, "different state comparison"),
                             (graph, "labeled graphs differ"), (report, "graph outcomes differ"),
                             (order, "do not alternate")):
            with self.subTest(damage.__name__):
                self.mac = measurement("Darwin")
                damage(self.mac["cases"]["token-ring"])
                self.assert_refused(text)

    def test_both_hosts_and_one_revision_are_required(self):
        self.assertEqual(decide([self.mac])["refusals"], ["Linux: expected one measurement, found 0"])
        self.assertEqual(decide([])["decision"], "refused")
        self.linux["revision"] = "def"
        self.assert_refused("one recorded revision")

    def test_a_time_below_the_resolution_refuses(self):
        self.mac["cases"]["binary-search"] = case(time=(0, 1))
        self.assert_refused("below the CLI's resolution")


class InputTests(unittest.TestCase):
    def test_check_line(self):
        line = ("native check: scenarios loaded in 0.100 s\n"
                "native check bakery: Inv=satisfied deadlock=satisfied; states=12 edges=34 "
                "identity=full-snapshot comparison=fingerprint64 fingerprint-collision-estimate=3.6e-18 "
                "(sample=12 retained identities, assuming uniform independent 64-bit hashes) "
                "starting-candidates=1 (all legal starts) excluded-candidates=(0 initial, 0 state, 0 action) "
                "requirements=(MET WITHIN SCOPE); "
                "search exhausted; search=1.205 s prepare=0.900 s\n")
        self.assertEqual(tool["parse_check"](line, "bakery"), {
            "comparison": "fingerprint64", "searchMilliseconds": 1205,
            "outcome": {"identity": "full-snapshot", "verdicts": "Inv=satisfied deadlock=satisfied",
                        "states": 12, "edges": 34}})
        for text in ("", line + line, line.replace("bakery", "token-ring")):
            with self.assertRaises(ValueError):
                tool["parse_check"](text, "bakery")

    @staticmethod
    def graph(order, edges, action=b"tick", representatives=()):
        def field(value): return struct.pack(">I", len(value)) + value
        body = b"STLAGRF2\x02" + field(b"hour-clock") + field(b"") + b"\x01" + struct.pack(">I", 0) + field(action) + field(b"")
        for number, name in enumerate(order):
            body += struct.pack(">BQB", 2, number, name == b"a") + field(name)
        for name, value in representatives:
            body += struct.pack(">BQ", 9, order.index(name)) + field(value)
        for source, target in edges:
            body += struct.pack(">BQIQ", 3, order.index(source), 0, order.index(target))
        return body + struct.pack(">B8QB", 255, len(order), 1, len(edges), 0, 0, 0, 0, 0, 0) + hashlib.sha256(body).digest()

    def test_graph_digest_ignores_numbering_and_keeps_labels(self):
        def digest(*arguments): return tool["graph_digest"](self.graph(*arguments), "hour-clock")
        first = digest([b"a", b"b", b"c"], [(b"a", b"b"), (b"b", b"c")])
        self.assertEqual((first["states"], first["initialStates"], first["edges"]), (3, 1, 2))
        self.assertEqual(first, digest([b"a", b"c", b"b"], [(b"b", b"c"), (b"a", b"b")]))
        self.assertNotEqual(first, digest([b"a", b"b", b"c"], [(b"a", b"b"), (b"a", b"c")]))
        self.assertNotEqual(first, digest([b"a", b"b", b"c"], [(b"a", b"b"), (b"b", b"c")], b"tock"))
        self.assertNotEqual(first, digest([b"a", b"b", b"d"], [(b"a", b"b"), (b"b", b"d")]))

    def test_graph_digest_covers_view_representatives(self):
        def digest(*values):
            return tool["graph_digest"](self.graph([b"a", b"b"], [], representatives=values), "hour-clock")
        first = digest((b"a", b"1"), (b"b", b"2"))
        self.assertEqual(first, digest((b"b", b"2"), (b"a", b"1")))
        self.assertNotEqual(first, digest((b"a", b"2"), (b"b", b"1")))
        self.assertNotEqual(first, digest((b"a", b"1")))

    def test_damaged_or_interrupted_graph_is_rejected(self):
        data = bytearray(self.graph([b"a"], []))
        for position in (30, len(data) - 33):
            damaged = bytearray(data)
            damaged[position] ^= 1
            with self.assertRaises(ValueError):
                tool["graph_digest"](bytes(damaged), "hour-clock")

    def test_decide_command_reports_refusal_in_its_status(self):
        with tempfile.TemporaryDirectory() as directory:
            paths = []
            for item in (measurement("Darwin"), measurement("Linux")):
                path = Path(directory) / item["host"]["system"]
                path.write_text(json.dumps(item), encoding="utf-8")
                paths.append(str(path))
            for selected, status, decision in ((paths, 0, "exact"), (paths[:1], 2, "refused")):
                output = io.StringIO()
                with patch("sys.argv", [str(script), "decide", *selected]), contextlib.redirect_stdout(output):
                    self.assertEqual(tool["main"](), status)
                self.assertEqual(json.loads(output.getvalue())["decision"], decision)

    def test_release_folder_is_recognized_in_either_case(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            for folder, accepted in (("release", True), ("out/Products/Release", True), ("out/Products/Debug", False)):
                validator = root / folder / "tlc-validate"
                validator.parent.mkdir(parents=True, exist_ok=True)
                validator.touch()
                # An accepted path reaches the checkout test, which fails because this folder is not a repository.
                with self.subTest(folder), patch.dict("os.environ", {"GIT_CEILING_DIRECTORIES": str(root.parent)}):
                    with self.assertRaises(subprocess.CalledProcessError if accepted else ValueError):
                        tool["measure"](validator, root, 5)

    def test_process_measurement(self):
        result = tool["run_process"]([sys.executable, "-c", "print('done')"], None, 60)
        self.assertEqual((result["exitCode"], result["output"].strip(), result["timedOut"]), (0, "done", False))
        self.assertGreater(result["peakResidentBytes"], 1_000_000)
        stopped = tool["run_process"]([sys.executable, "-c", "import time; time.sleep(60)"], None, 0.2)
        self.assertTrue(stopped["timedOut"])
        self.assertIn("exceeded", tool["failure_of"](stopped, 0.2))


if __name__ == "__main__":
    unittest.main()
