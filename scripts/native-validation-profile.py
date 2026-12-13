#!/usr/bin/env python3
"""Check an existing native validation profile and summarize its measured phases."""

import argparse
import gzip
import hashlib
import json
import math
from pathlib import Path
import struct
import zlib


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
NATIVE_GRAPH_FOOTER = struct.Struct(">B8QB32s")


def number(record, field):
    value = record.get(field)
    try:
        valid = type(value) in (int, float) and math.isfinite(value) and value >= 0
    except OverflowError:
        valid = False
    if not valid:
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


def graph_metadata(path, case_id):
    """Check the native writer's envelope and counts without interpreting graph events."""
    case_bytes = case_id.encode("utf-8")
    header = b"STLAGRF2\x02" + struct.pack(">I", len(case_bytes)) + case_bytes + bytes(4)
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rb") as stream:
        if stream.read(len(header)) != header:
            raise ValueError("native graph header does not match the profile case")
        digest = hashlib.sha256(header)
        tail = b""
        while chunk := stream.read(1024 * 1024):
            block = tail + chunk
            if len(block) > NATIVE_GRAPH_FOOTER.size:
                digest.update(block[:-NATIVE_GRAPH_FOOTER.size])
            tail = block[-NATIVE_GRAPH_FOOTER.size:]
    if len(tail) != NATIVE_GRAPH_FOOTER.size:
        raise ValueError("native graph footer is missing")
    marker, states, initials, edges, excluded, unsupported, _, _, _, completion, checksum = (
        NATIVE_GRAPH_FOOTER.unpack(tail)
    )
    if (marker != 255 or initials > states or excluded or unsupported
            or completion not in (0, 1, 2, 3) or checksum != digest.digest()):
        raise ValueError("invalid native graph footer")
    return {"caseID": case_id, "states": states, "initialStates": initials,
            "edges": edges, "completion": completion, "bytes": path.stat().st_size}


def summarize(profile, report=None, graph=None):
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
    if (sampled_states == 0 and any(estimated[field] != 0 for field in ESTIMATED_FIELDS[:-1])
            or sampled_edges == 0 and estimated["estimatedEdgeWriteSeconds"] != 0):
        raise ValueError("event estimates require sampled events")
    graph_complete = None
    if graph is not None:
        if graph["caseID"] != case_id or graph["states"] != states or graph["edges"] != edges:
            raise ValueError("native graph and profile have different case or event counts")
        graph_complete = graph["completion"] == 0
        if graph_complete and (graph["initialStates"] == 0 or calls != states):
            raise ValueError("a complete graph requires initial states and one expansion per state")
    if report is not None:
        if report.get("schema") != "swifttla.native-validation-report":
            raise ValueError("unsupported native validation report schema")
        if type(report.get("graphComplete")) is not bool:
            raise ValueError("native validation report requires a Boolean graphComplete")
        if graph is None:
            raise ValueError("native report requires its matching graph")
        if any(count(report, field) != graph[field] for field in ("states", "initialStates", "edges")):
            raise ValueError("native report and graph have different state or edge counts")
        if report["graphComplete"] != graph_complete or graph["completion"] == 3:
            raise ValueError("native report and graph have different completion evidence")
        maximum_states = count(report, "maximumStates")
        if maximum_states == 0 or states > maximum_states:
            raise ValueError("native graph exceeds the report's state budget")

    return {
        "caseID": case_id,
        "graphComplete": graph_complete,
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
    parser.add_argument("--graph", type=Path, help="matching native graph artifact to measure in bytes")
    parser.add_argument("--process-receipt", type=Path, help="TLC tlc-process.json to report its timeout")
    parser.add_argument("--job-limit-seconds", type=float, help="hosted job limit from the run configuration")
    args = parser.parse_args()
    try:
        profile = read_object(args.profile)
        summary = summarize(profile)
        report = read_object(args.report) if args.report else None
        graph_path = args.graph
        if args.report:
            graph_path = graph_path or args.report.with_name("machine.bin.gz")
            if graph_path.resolve().parent != args.report.resolve().parent:
                raise ValueError("native graph and report must be from the same directory")
        if graph_path:
            graph = graph_metadata(graph_path, summary["caseID"])
            summary = summarize(profile, report, graph)
            summary["graphBytes"] = graph["bytes"]
        if args.process_receipt:
            receipt = read_object(args.process_receipt)
            if receipt.get("caseID") != summary["caseID"]:
                raise ValueError("TLC process receipt identifies a different case")
            timeout = number(receipt, "timeout")
            if timeout == 0:
                raise ValueError("TLC process timeout must be positive")
            summary["tlcProcessTimeoutSeconds"] = timeout
        if args.job_limit_seconds is not None:
            limit = number({"job limit": args.job_limit_seconds}, "job limit")
            if limit == 0:
                raise ValueError("hosted job limit must be positive")
            summary["hostedJobLimitSeconds"] = limit
        print(json.dumps(summary, indent=2, allow_nan=False))
    except (OSError, ValueError, TypeError, EOFError, zlib.error) as error:
        parser.exit(2, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
