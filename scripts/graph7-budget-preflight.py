#!/usr/bin/env python3
"""Report state-budget headroom for the reviewed, unreduced Graph 7 export.

Pass the directory containing the candidate's exported TestMCReachability.tla
and .cfg. The result is a planning diagnostic. This tool runs no checker and
never supplies admission evidence. An unknown input or a cap at or above the
lower bound still needs a complete comparison.
"""

import argparse
import hashlib
import json
import math
from pathlib import Path
import re


CASE_ID = "tlc-test-mc-reachability"
REVIEWED_REVISION = "fcf08ba4a1548893c47d6f3755566c22593af654"
REVIEWED_FILES = {
    "TestMCReachability.tla": "62c3ba16735ddc6fe04b0de715ff87246096d7e0b620f4e75710a6342cc66808",
    "TestMCReachability.cfg": "1b1dfa493b32b594b1b62792b2edaef3536ca405c6863f7007e4d049735cd15c",
}
REGISTRY = Path(__file__).resolve().parents[1] / "Examples/Verification/FiniteGraph/cases.json"


def graph_from_module(module):
    match = re.search(r"^__SwiftTLAParameter2 == <<(.*)>>$", module, re.MULTILINE)
    if match is None:
        raise ValueError("missing reviewed graph literal")
    rows = re.findall(r"\{([^}]*)\}", match[1])
    graph = {i: {int(n) for n in re.findall(r"\d+", row)} for i, row in enumerate(rows, 1)}
    if len(graph) != 50 or any(not targets <= graph.keys() for targets in graph.values()):
        raise ValueError("unexpected reviewed graph domain")
    return graph


def expand(graph, frontier, discovered, order):
    frontier, discovered = set(frontier), set(discovered)
    parents = set()
    for node in order:
        if node not in frontier or not frontier <= discovered:
            raise ValueError(f"node {node} is not available in the reviewed frontier")
        targets = graph[node] - {node}
        if not targets or 50 in targets:
            raise ValueError(f"expansion of {node} may stop the reviewed path")
        fresh = targets - discovered
        frontier.remove(node)
        frontier.update(fresh)
        discovered.update(fresh)
        parents.update((node, target) for target in fresh)
    return frontier, discovered, parents


def lower_bound(graph):
    # InitCheck discovers 1. Explore removes one pending node, and Each
    # processes every fresh target before the next Explore. The projection
    # keeps the pending set S and the first-discovery tree T.
    frontier, discovered, _ = expand(graph, {1}, {1}, [1, 35, 3, 34, 9, 49, 22, 4, 8, 42, 13])
    if len(discovered) != 27:
        raise ValueError("unexpected discovery count after the shared prefix")

    def orders(a, b):
        return [[a], [b], [a, b], [b, a]]

    sides = [[], [37], [43], [37, 43]]
    blocks = [
        orders(20, 41), orders(47, 27), orders(10, 12),
        [left + middle + right for left in sides for right in sides
         if set(left).isdisjoint(right) for middle in [[18, 28], [28, 18]]],
        [[33], [33, 36], [33, 39], [33, 36, 39], [36, 33], [36, 33, 39], [39, 33], [39, 33, 36]],
        [order for pair in [[14, 29], [29, 14]] for order in [pair, [45] + pair, pair + [45]]],
        orders(32, 40), orders(25, 6),
    ]
    used = set()
    factors = []
    for block in blocks:
        domain = {node for order in block for node in order}
        if not domain <= frontier or not domain.isdisjoint(used):
            raise ValueError("counting blocks do not have independent pending nodes")
        used.update(domain)
        outcomes = [expand(graph, frontier, discovered, order) for order in block]
        discovered = outcomes[0][1]
        if any(known != discovered for _, known, _ in outcomes):
            raise ValueError("a counting block does not share its discovered set")
        projections = {(frozenset(pending & domain), frozenset(parents))
                       for pending, _, parents in outcomes}
        if len(projections) != len(block):
            raise ValueError("counting block outcomes have merged")
        # Every later block uses only the common frontier. Discovery is
        # monotone, so neither the earlier parents nor pending differences
        # on the earlier block's domain can change in a later block.
        frontier = set.intersection(*(pending for pending, _, _ in outcomes))
        factors.append(len(projections))

    removable = {26, 5, 17, 31, 7, 38, 48, 23, 24, 19, 44}
    if len(discovered) != 45 or not removable <= frontier or not removable.isdisjoint(used):
        raise ValueError("independent removals are unavailable")
    for node in removable:
        if expand(graph, frontier, discovered, [node]) != (frontier - {node}, discovered, set()):
            raise ValueError(f"removal of {node} changes more than the pending set")
    return math.prod(factors) * 2 ** len(removable)


def budget_status(limit, bound):
    if bound is None:
        return {"limit": limit, "headroomAfterLowerBound": None, "result": "unverified-input"}
    headroom = limit - bound
    return {"limit": limit, "headroomAfterLowerBound": headroom,
            "result": "exceeds" if headroom < 0 else "undetermined"}


def inspect(export, registry, generated_limit=None, native_limit=None):
    cases = json.loads(registry.read_text(encoding="utf-8"))["cases"]
    matches = [case for case in cases if case["id"] == CASE_ID]
    if len(matches) != 1:
        raise ValueError(f"expected exactly one registry entry for {CASE_ID}")
    case = matches[0]
    upstream_limit = case["exploration"]["maximumStateLimit"]
    if type(upstream_limit) is not int or upstream_limit <= 0:
        raise ValueError("invalid upstream state limit")
    default_limit = max(10_000_000, upstream_limit)
    limits = {
        "generatedOracle": generated_limit if generated_limit is not None else default_limit,
        "nativeExhaustive": native_limit if native_limit is not None else default_limit,
        "upstreamComparisonGeneratedSide": upstream_limit,
    }

    files = {}
    digests = {}
    for name in REVIEWED_FILES:
        try:
            files[name] = (export / name).read_bytes()
            digests[name] = hashlib.sha256(files[name]).hexdigest()
        except FileNotFoundError:
            digests[name] = None
    bound = None
    if digests == REVIEWED_FILES:
        bound = lower_bound(graph_from_module(files["TestMCReachability.tla"].decode("utf-8")))
    return {
        "caseID": CASE_ID,
        "reviewedExportRevision": REVIEWED_REVISION,
        "reviewedSHA256": REVIEWED_FILES,
        "inputSHA256": digests,
        "reachableStateLowerBound": bound,
        "budgets": {phase: budget_status(limit, bound) for phase, limit in limits.items()},
    }


def positive_count(text):
    count = int(text)
    if count <= 0:
        raise argparse.ArgumentTypeError("state limits must be positive integers")
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", type=Path, help="directory of the candidate's Graph 7 export")
    parser.add_argument("--registry", type=Path, default=REGISTRY)
    parser.add_argument("--generated-cap", type=positive_count, help="override the reported oracle invocation limit")
    parser.add_argument("--native-cap", type=positive_count, help="override the reported exhaustive native limit")
    args = parser.parse_args()
    print(json.dumps(inspect(args.export, args.registry, args.generated_cap, args.native_cap), indent=2))


if __name__ == "__main__":
    main()
