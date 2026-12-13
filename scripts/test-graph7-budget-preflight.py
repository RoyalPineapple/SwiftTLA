"""Controls for the offline Graph 7 budget diagnostic."""

import hashlib
import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


preflight = runpy.run_path(str(Path(__file__).with_name("graph7-budget-preflight.py")))
inspect = preflight["inspect"]
bound = 1_811_939_328
graph_literal = (
    "__SwiftTLAParameter2 == <<"
    "{35, 8}, {15, 22, 23, 46, 50}, {20, 26, 34}, {18, 28, 37, 43, 5}, {18, 28}, "
    "{44}, {14, 29}, {42, 45}, {20, 49}, {10, 12, 31, 47}, {1, 29, 30, 35, 42, 8}, "
    "{22, 31}, {10, 12, 22, 27}, {23, 24, 48}, {22, 49, 9}, {35, 50, 9}, {10}, "
    "{21, 25, 39}, {29, 33, 43, 7}, {16, 41}, {}, {36, 39, 4, 47}, {7}, {12, 22, 23}, "
    "{39, 44, 5, 6}, {3, 35}, {10, 13, 17}, {25, 32, 33, 43, 6}, {23, 30, 40, 45}, "
    "{23, 50}, {24, 38}, {19, 33}, {14, 38, 48, 6, 7}, {20, 3, 9}, {20, 3, 41}, "
    "{10, 38, 47}, {21, 43}, {10, 36, 48, 6}, {36, 38, 39}, {19, 43}, {16}, {29, 45}, "
    "{32}, {38, 39}, {40}, {15, 16, 50, 9}, {17}, {24, 31}, {13, 22, 34}, {23, 35, 50}>>\n"
)


class Graph7BudgetPreflightTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.export = Path(directory.name)
        self.registry = self.export / "cases.json"
        self.write_limit(1_000_000)
        self.module = self.export / "TestMCReachability.tla"
        self.cfg = self.export / "TestMCReachability.cfg"
        self.module.write_text(graph_literal, encoding="utf-8")
        self.cfg.write_text("CONSTANT initials = {1}\nCONSTANT violations = {50}\n", encoding="utf-8")
        fixture_hashes = {path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                          for path in [self.module, self.cfg]}
        patch_hashes = patch.dict(inspect.__globals__, {"REVIEWED_FILES": fixture_hashes})
        patch_hashes.start()
        self.addCleanup(patch_hashes.stop)

    def write_limit(self, limit):
        self.registry.write_text(json.dumps({"cases": [{
            "id": "tlc-test-mc-reachability", "exploration": {"maximumStateLimit": limit},
        }]}), encoding="utf-8")

    def test_derivation_exceeds_registry_and_default_limits(self):
        result = inspect(self.export, self.registry)
        self.assertEqual(result["reachableStateLowerBound"], bound)
        self.assertEqual(result["budgets"]["generatedOracle"], {
            "limit": 10_000_000, "headroomAfterLowerBound": -1_801_939_328, "result": "exceeds",
        })
        self.assertEqual(result["budgets"]["nativeExhaustive"], result["budgets"]["generatedOracle"])
        self.assertEqual(result["budgets"]["upstreamComparisonGeneratedSide"], {
            "limit": 1_000_000, "headroomAfterLowerBound": -1_810_939_328, "result": "exceeds",
        })

    def test_headroom_and_exact_boundary_remain_undetermined(self):
        self.write_limit(bound + 1)
        result = inspect(self.export, self.registry, generated_limit=bound, native_limit=bound - 1)
        self.assertEqual(result["budgets"]["upstreamComparisonGeneratedSide"], {
            "limit": bound + 1, "headroomAfterLowerBound": 1, "result": "undetermined",
        })
        self.assertEqual(result["budgets"]["generatedOracle"]["result"], "undetermined")
        self.assertEqual(result["budgets"]["generatedOracle"]["headroomAfterLowerBound"], 0)
        self.assertEqual(result["budgets"]["nativeExhaustive"]["result"], "exceeds")

    def test_changed_selection_or_module_cannot_reuse_bound(self):
        original = self.cfg.read_bytes()
        self.cfg.write_bytes(original + b"VIEW projected\n")
        self.assert_unverified()
        self.cfg.write_bytes(original)
        self.module.write_text(graph_literal.replace("{35, 8}", "{35, 9}"), encoding="utf-8")
        self.assert_unverified()
        self.module.unlink()
        self.assert_unverified()

    def assert_unverified(self):
        result = inspect(self.export, self.registry)
        self.assertIsNone(result["reachableStateLowerBound"])
        self.assertEqual({budget["result"] for budget in result["budgets"].values()}, {"unverified-input"})


if __name__ == "__main__":
    unittest.main()
