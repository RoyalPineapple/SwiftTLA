#!/usr/bin/env python3
"""Check an existing native validation profile and summarize its measured phases."""

import argparse
import json
import math
from pathlib import Path


SCHEMAS = {"swifttla.native-validation-profile.v3", "swifttla.native-validation-profile.v4"}
MEASURED_FIELDS = (
    "successorSeconds", "invariantSeconds", "reachabilitySeconds", "constraintSeconds",
    "seenLookupSeconds", "seenHashSeconds", "seenProbeSeconds", "seenInsertSeconds",
    "configurationSeconds", "eventSeconds",
)
ESTIMATED_FIELDS = (
    "estimatedTypedProjectionSeconds", "estimatedCanonicalEncodingSeconds",
    "estimatedStateWriteSeconds", "estimatedEdgeWriteSeconds",
)


def number(record, field):
    value = record.get(field)
    if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
        raise ValueError(f"{field} must be a nonnegative finite number")
    return value


def count(record, field):
    value = record.get(field)
    if type(value) is not int or value < 0:
        raise ValueError(f"{field} must be a nonnegative integer")
    return value


def read_object(path):
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"{path} must contain a JSON object")
    return value


def summarize(profile, report=None):
    if profile.get("schema") not in SCHEMAS:
        raise ValueError("unsupported native validation profile schema")
    case_id = profile.get("caseID")
    if not isinstance(case_id, str) or not case_id:
        raise ValueError("native validation profile requires caseID")
    elapsed = number(profile, "elapsedSeconds")
    exploration = number(profile, "explorationSeconds")
    measured = {field: number(profile, field) for field in MEASURED_FIELDS}
    estimated = {field: number(profile, field) for field in ESTIMATED_FIELDS}
    if exploration > elapsed or any(value > exploration for value in measured.values()):
        raise ValueError("a measured phase exceeds its enclosing duration")
    if not math.isclose(
        measured["seenLookupSeconds"],
        measured["seenHashSeconds"] + measured["seenProbeSeconds"],
        rel_tol=1e-12,
        abs_tol=1e-9,
    ):
        raise ValueError("seen lookup does not equal hash plus probe")

    states = count(profile, "stateEvents")
    edges = count(profile, "edgeEvents")
    calls = count(profile, "successorCalls")
    sampled_states = count(profile, "sampledStates")
    sampled_edges = count(profile, "sampledEdges")
    if calls > states or sampled_states != (states + 255) // 256 or sampled_edges != (edges + 1023) // 1024:
        raise ValueError("event, expansion or sampling counts do not match")
    if report is not None:
        if report.get("schema") != "swifttla.native-validation-report":
            raise ValueError("unsupported native validation report schema")
        if count(report, "states") != states or count(report, "edges") != edges:
            raise ValueError("native report and profile have different state or edge counts")
        if type(report.get("graphComplete")) is not bool:
            raise ValueError("native validation report requires a Boolean graphComplete")

    return {
        "caseID": case_id,
        "graphComplete": report["graphComplete"] if report is not None else None,
        "elapsedSeconds": elapsed,
        "explorationSeconds": exploration,
        "otherEvidenceSeconds": elapsed - exploration,
        "measuredPhaseSeconds": measured,
        "estimatedEventPhaseSeconds": estimated,
        "counts": {
            "states": states,
            "edges": edges,
            "successorCalls": calls,
            "sampledStates": sampled_states,
            "sampledEdges": sampled_edges,
        },
        "accounting": (
            "Phase timings overlap. Seen lookup includes hashing and probing. "
            "Event estimates extrapolate sampled observations and are not additive."
        ),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", type=Path, help="existing machine.bin.profile.json")
    parser.add_argument("--report", type=Path, help="matching native report.json")
    parser.add_argument("--graph", type=Path, help="retained graph artifact to measure in bytes")
    parser.add_argument("--process-receipt", type=Path, help="TLC tlc-process.json to report its timeout")
    parser.add_argument("--job-limit-seconds", type=float, help="hosted job limit from the run configuration")
    args = parser.parse_args()
    try:
        profile = read_object(args.profile)
        report = read_object(args.report) if args.report else None
        summary = summarize(profile, report)
        if args.graph:
            summary["graphBytes"] = args.graph.stat().st_size
        if args.process_receipt:
            receipt = read_object(args.process_receipt)
            if receipt.get("caseID") != summary["caseID"]:
                raise ValueError("TLC process receipt identifies a different case")
            summary["tlcProcessTimeoutSeconds"] = number(receipt, "timeout")
        if args.job_limit_seconds is not None:
            summary["hostedJobLimitSeconds"] = number(
                {"limit": args.job_limit_seconds}, "limit")
        print(json.dumps(summary, indent=2, allow_nan=False))
    except (OSError, ValueError, TypeError) as error:
        parser.exit(2, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
