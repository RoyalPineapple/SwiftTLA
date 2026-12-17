#!/usr/bin/env python3
"""Run the already-built Ticket Office checker with a bounded wall clock."""

import argparse
import base64
from contextlib import ExitStack
import hashlib
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import uuid


def validate_host_result(output, request):
    receipt = output["receipt"]
    reported_request = receipt["request"]
    configuration = [{"name": "reserveFirst", "value": {"version": 1, "tag": "bool", "value": request["reserveFirst"]}}]
    property_name = request["property"]
    expected = request["expectation"]
    if (type(receipt["schemaVersion"]) is not int or receipt["schemaVersion"] != 1
            or reported_request["name"] != property_name or reported_request["model"] != "TicketOffice"
            or reported_request["scenario"] != "ticket-office" or not reported_request["compilationIdentity"]
            or json.dumps(reported_request["configuration"], sort_keys=True) != json.dumps(configuration, sort_keys=True)
            or reported_request["properties"] != {property_name: expected} or reported_request.get("deadlock") is not None
            or reported_request["stateComparison"] != request["comparison"]
            or type(reported_request["maximumStates"]) is not int
            or reported_request["maximumStates"] != request["maximumStates"]
            or type(reported_request["timeoutSeconds"]) not in (int, float)
            or reported_request["timeoutSeconds"] != request["timeoutSeconds"]):
        raise ValueError("checker receipt does not match the invocation")
    origin = receipt["origin"]
    scope = receipt["scope"]
    results = receipt["properties"]
    if (not origin["runID"] or origin["toolVersions"] != request["toolVersions"]
            or not isinstance(receipt["summary"], str) or not receipt["summary"]
            or scope["identity"] != "fullSnapshot" or scope["startingSelection"] != "configuredCandidates"
            or scope["behavior"] != "specification" or scope.get("viewOperator") is not None
            or scope["enumeratesAllInitialStates"] is not True or type(scope["startingCandidates"]) is not int
            or scope["startingCandidates"] != 1 or type(scope["maximumStates"]) is not int
            or scope["maximumStates"] != request["maximumStates"] or scope["comparison"] != request["comparison"]
            or scope["stop"] not in ("exhausted", "counterexample", "stateLimit")
            or results.keys() != {property_name} or results[property_name]["expected"] != expected
            or receipt.get("deadlock") is not None or not isinstance(receipt["exactIssues"], list)):
        raise ValueError("checker receipt has incomplete or inconsistent scope")
    observed = results[property_name].get("observed")
    if observed not in (None, expected):
        raise ValueError("the observed property differs from the accepted expectation")
    completed = (scope["stop"] == "exhausted" and scope["comparison"] == "exact"
                 and observed == expected and not receipt["exactIssues"])
    severity = output["severity"]
    if (severity != ("success" if completed else "warning") or (request["strict"] and not completed)):
        raise ValueError("checker disposition disagrees with the reported evidence or selected policy")
    if completed:
        # The checker decides completeness and states what is missing in exactIssues. Nothing here decides it again.
        # This only refuses a receipt whose own numbers contradict the success it claims.
        traversal = scope["traversal"]
        counts = [traversal[name] for name in ("initialIdentities", "distinctStates", "retainedTransitions")]
        refused = [traversal["exclusions"][name] for name in ("initialStateCandidates", "successorStateCandidates",
                                                              "actionCandidates", "frozenCandidates")]
        refused.append(traversal.get("queueCapacityRejections", 0))
        initial, distinct, retained = counts
        omitted = [traversal.get(name) for name in ("viewOmittedSnapshots", "fingerprintOmittedSnapshots")]
        if (traversal["identity"] != scope["identity"] or traversal["comparison"] != scope["comparison"]
                or scope.get("viewName") is not None or any(type(count) is not int for count in counts + refused)
                or not 0 < initial <= scope["startingCandidates"] or not initial <= distinct <= scope["maximumStates"]
                or retained < 0 or any(refused) or traversal["dependsOnTraversal"] is not False
                or any(value is not None and value is not False for value in omitted)):
            raise ValueError("completed checker traversal lacks exact completion evidence")
    if output["source"] not in ("fresh", "reused"):
        raise ValueError("unknown checker evidence source")
    if output["source"] == "reused" and (request["fresh"] or request["manifest"] is None or not completed
                                         or output.get("stagedEntry") is not None or not cacheable_observation(receipt)):
        raise ValueError("unexpected reused checker evidence")
    # A fresh receipt carries this invocation's ID. A reused one keeps the ID of the run that produced it.
    if (origin["runID"] == request["runID"]) != (output["source"] == "fresh"):
        raise ValueError("checker receipt belongs to another run")


def cacheable_observation(receipt):
    population = receipt.get("startingPopulationDigest")
    return (receipt.get("counterexample") is None and isinstance(population, str)
            and re.fullmatch(r"[0-9a-f]{64}", population) is not None
            and all(result["expected"] == "satisfied" and result.get("observed") == "satisfied"
                    for result in receipt["properties"].values()))


def withdraw_entries(cache):
    # The key needs the host's starting states, and the host can stop before it has one. So withdraw every entry.
    for entry in cache.iterdir():
        if re.fullmatch(r"[0-9a-f]{64}\.json", entry.name):
            entry.unlink(missing_ok=True)


def promote_staged_entry(output, stage, cache):
    name = output.get("stagedEntry")
    if name is None:
        return
    if (output["source"] != "fresh" or output["severity"] != "success" or stage is None
            or not cacheable_observation(output["receipt"])
            or re.fullmatch(r"[0-9a-f]{64}\.json", name) is None):
        raise ValueError("unexpected pending cache entry")
    pending = stage / name
    if pending.is_symlink() or not pending.is_file():
        raise ValueError("missing pending cache file")
    envelope = json.loads(pending.read_bytes())
    payload = base64.b64decode(envelope["payload"], validate=True)
    version, key = envelope["version"], envelope["key"]
    checksum = hashlib.sha256(f"{version}\n{key}\n".encode("utf-8") + payload).hexdigest()
    if (type(version) is not int or version != 1 or key != name.removesuffix(".json")
            or envelope["checksum"] != checksum
            or json.dumps(json.loads(payload), sort_keys=True) != json.dumps(output["receipt"], sort_keys=True)):
        raise ValueError("pending cache file differs from the returned receipt")
    os.replace(pending, cache / name)


def run_host(args, invocation):
    started = time.monotonic()
    result = None
    # A file keeps everything the host wrote to standard error, including after a timeout.
    with tempfile.TemporaryFile("w+", encoding="utf-8", errors="replace") as log:
        try:
            # The host runs the native checker in-process and launches no child tools.
            result = subprocess.run([str(args.host.resolve())], input=json.dumps(invocation), text=True,
                                    stdout=subprocess.PIPE, stderr=log, timeout=args.timeout, check=False)
        except subprocess.TimeoutExpired:
            pass
        except OSError as error:
            print(f"error: Ticket Office build check could not launch the compiled host ({error}).", file=sys.stderr)
            return None, 1
        log.seek(0)
        reported = log.read()
    # subprocess counts its deadline after launch. A late success is a timeout, but a failure stays a failure.
    if result is None or (result.returncode == 0 and time.monotonic() - started > args.timeout):
        sys.stderr.write(reported)
        # The host writes only diagnostics. Any line that is not a warning is a violation, a crash or unexplained,
        # so the deadline cannot excuse it.
        failed = invocation["strict"] or not all(re.match(r"(.+:\d+:\d+: )?warning: ", line)
                                                 for line in reported.splitlines() if line.strip())
        print(f"{'error' if failed else 'warning'}: Ticket Office {args.property} timed out after {args.timeout:g}s "
              f"(reserveFirst={args.reserve_first}, expectation={args.expect}, "
              f"comparison={args.comparison}, maximumStates={args.maximum_states}).", file=sys.stderr)
        print(json.dumps({"outcome": "timeout", "timeoutSeconds": args.timeout}, sort_keys=True))
        return None, 1 if failed else 0
    result.stderr = reported
    if result.returncode < 0:
        sys.stderr.write(reported)
        print(f"error: Ticket Office build check host stopped with signal {-result.returncode}.", file=sys.stderr)
        return None, 1
    return result, result.returncode


def ensure_visible_warning(output, property_name, stderr):
    prefix = f"warning: {property_name}:"
    if output["severity"] == "warning" and not any(line.startswith(prefix) for line in stderr.splitlines()):
        summary = " ".join(output["receipt"]["summary"].splitlines())
        print(f"warning: Ticket Office {property_name}: exact completion evidence is incomplete. {summary}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True, type=Path, help="compiled ticket-office-build-check executable")
    parser.add_argument("--reserve-first", choices=("true", "false"), default="true")
    parser.add_argument("--property", default="oneSeat")
    parser.add_argument("--expect", choices=("satisfied", "violated"), default="satisfied")
    parser.add_argument("--maximum-states", type=int, default=32)
    parser.add_argument("--timeout", type=float, default=15, metavar="SECONDS")
    parser.add_argument("--comparison", choices=("exact", "fingerprint64"), default="exact")
    parser.add_argument("--policy", choices=("warn", "strict"), default="warn")
    parser.add_argument("--tool-version", action="append", required=True, metavar="TOOL=VERSION")
    parser.add_argument("--manifest", type=Path, help="explicit complete build input manifest for cache reuse")
    parser.add_argument("--cache", type=Path, help="local evidence cache directory")
    parser.add_argument("--fresh", action="store_true", help="withdraw every cache entry, then execute the checker")
    args = parser.parse_args()

    if args.maximum_states <= 0 or not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--maximum-states and --timeout must be positive finite limits")
    if (args.manifest is None) != (args.cache is None):
        parser.error("supply both --manifest and --cache to enable reuse")
    versions = {}
    for entry in args.tool_version:
        tool, _, version = entry.partition("=")
        if not tool or not version or tool in versions:
            parser.error("specify each tool version once as TOOL=VERSION")
        versions[tool] = version

    invocation = {
        "runID": str(uuid.uuid4()),
        "reserveFirst": args.reserve_first == "true",
        "property": args.property,
        "expectation": args.expect,
        "maximumStates": args.maximum_states,
        "timeoutSeconds": args.timeout,
        "comparison": args.comparison,
        "strict": args.policy == "strict",
        "toolVersions": versions,
        "manifest": str(args.manifest.resolve()) if args.manifest else None,
        "cacheDirectory": str(args.cache.resolve()) if args.cache else None,
        "fresh": args.fresh,
    }
    with ExitStack() as stack:
        stage = None
        cache = args.cache.resolve() if args.cache else None
        if cache is not None:
            try:
                cache.mkdir(parents=True, exist_ok=True)
                if args.fresh:
                    withdraw_entries(cache)
                stage = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix=".pending-", dir=cache)))
            except OSError as error:
                if args.fresh:
                    print(f"error: Ticket Office build check could not withdraw the earlier results and prepare a forced run "
                          f"({error}).", file=sys.stderr)
                    return 1
                invocation["manifest"] = invocation["cacheDirectory"] = None
        invocation["stagingDirectory"] = str(stage) if stage is not None else None
        result, status = run_host(args, invocation)
        if result is None:
            return status
        if status == 0:
            try:
                output = json.loads(result.stdout)
                validate_host_result(output, invocation)
                promote_staged_entry(output, stage, cache)
                ensure_visible_warning(output, invocation["property"], result.stderr)
            except (OSError, ValueError, AttributeError, KeyError, TypeError) as error:
                print(f"error: Ticket Office build check did not return valid evidence ({error}).", file=sys.stderr)
                return 1
        sys.stdout.write(result.stdout)
        sys.stderr.write(result.stderr)
        return status


if __name__ == "__main__":
    sys.exit(main())
