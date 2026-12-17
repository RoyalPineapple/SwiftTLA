#!/usr/bin/env python3
"""Exercise the post-build command against an already-built Ticket Office host."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def result_without_origin(receipt):
    return {key: value for key, value in receipt.items() if key != "origin"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True, type=Path)
    parser.add_argument("--tool-version", action="append", required=True, metavar="TOOL=VERSION")
    parser.add_argument("--manifest", type=Path,
                        help="complete build input closure for the optional reuse and invalidation run")
    parser.add_argument("--changed-host", type=Path, help="separately built host with the seat-hold guard removed")
    parser.add_argument("--changed-manifest", type=Path, help="complete build inputs of the separately built host")
    args = parser.parse_args()
    if args.changed_host or args.changed_manifest:
        if not (args.manifest and args.changed_host and args.changed_manifest):
            parser.error("a changed host comparison needs both hosts' complete manifests")
    run_command = Path(__file__).with_name("run-ticket-office-build-check.py")
    command = [sys.executable, str(run_command), "--host", str(args.host.resolve())]
    for version in args.tool_version:
        command.extend(["--tool-version", version])

    def run(case, *flags, status=0, stop=None, observed=None, expected="satisfied", source="fresh", diagnostic=None):
        start = time.monotonic()
        process = subprocess.run(command + list(flags), capture_output=True, text=True, check=False)
        seconds = time.monotonic() - start
        output = json.loads(process.stdout) if process.stdout else {}
        detail = f"{case}: status={process.returncode}\n{process.stderr}\n{process.stdout}"
        require(process.returncode == status, detail)
        if diagnostic is not None:
            require(re.search(diagnostic, process.stderr) is not None, detail)
        receipt = output.get("receipt")
        if stop == "timeout":
            require(output.get("outcome") == "timeout" and receipt is None, detail)
        elif stop is None:
            require(receipt is None, detail)
        else:
            require(receipt is not None and output.get("source") == source, detail)
            require(receipt["scope"]["stop"] == stop and receipt["scope"]["identity"] == "fullSnapshot", detail)
            observation = receipt["properties"]["oneSeat"]
            require(observation["expected"] == expected and observation.get("observed") == observed, detail)
        print(json.dumps({"case": case, "elapsedSeconds": seconds, "exit": process.returncode,
                          "source": output.get("source"), "stop": stop,
                          "runID": receipt["origin"]["runID"] if receipt else None}, sort_keys=True))
        return receipt

    broken = run("no-reservation", "--reserve-first", "false", status=1, stop="counterexample", observed="violated",
                 diagnostic=r"TicketOffice\.swift:[1-9]\d*:[1-9]\d*: error: .*oneSeat was violated, expected satisfied")
    counterexample = broken["counterexample"]
    actions = [step["action"] for step in counterexample["steps"] if step.get("action")]
    require(counterexample["publicSendReplay"] and len(actions) == 4
            and all(action.startswith("begin(") for action in actions[:2])
            and all(action.startswith("approve(") for action in actions[2:]), f"Unexpected replay: {counterexample}")
    fixed = run("reservation", "--policy", "strict", stop="exhausted", observed="satisfied")
    require(fixed["scope"]["comparison"] == "exact" and not fixed["exactIssues"], f"Incomplete repaired run: {fixed}")
    traversal = fixed["scope"]["traversal"]
    require(traversal["initialIdentities"] == 1 and traversal["distinctStates"] == 5
            and traversal["retainedTransitions"] == 6, f"Unexpected repaired graph: {traversal}")
    run("unknown-property", "--property", "unknown", status=1, diagnostic=r"error: .*no selected property")
    run("invalid-configuration", "--reserve-first", "unknown", status=2, diagnostic=r"error: .*invalid choice")
    run("invalid-budget", "--maximum-states", "0", status=2, diagnostic=r"error: .*positive finite limits")
    for policy, status, severity in (("warn", 0, "warning"), ("strict", 1, "error")):
        run(f"cap-{policy}", "--maximum-states", "1", "--policy", policy, status=status, stop="stateLimit",
            diagnostic=rf"{severity}: .*reached its state limit")
        run(f"timeout-{policy}", "--timeout", "0.000001", "--policy", policy, status=status, stop="timeout",
            diagnostic=rf"{severity}: .*timed out")
    anticipated = run("anticipated-counterexample", "--reserve-first", "false", "--expect", "violated",
                      stop="counterexample", observed="violated", expected="violated")
    require(anticipated["counterexample"]["publicSendReplay"], "Lost the anticipated violation witness")

    with tempfile.TemporaryDirectory(prefix="ticket-office-controls-") as directory:
        temp = Path(directory)
        failed_host = temp / "failed-host"
        run("missing-host", "--host", str(failed_host), status=1, diagnostic=r"error: .*could not launch")
        failed_host.write_text('#!/bin/sh\nkill -TERM "$$"\n', encoding="utf-8")
        failed_host.chmod(0o700)
        run("host-terminated", "--host", str(failed_host), status=1, diagnostic=r"error: .*stopped with signal")
        failed_host.write_text("""#!/bin/sh
printf '%s\\n' '{"receipt": {}, "source": "fresh", "severity": "success"}'
""", encoding="utf-8")
        run("empty-receipt", "--host", str(failed_host), status=1, diagnostic=r"error: .*did not return valid evidence")
        failed_host.write_text(f"""#!/usr/bin/env python3
import subprocess
import sys

result = subprocess.run([{str(args.host.resolve())!r}], input=sys.stdin.buffer.read(), capture_output=True, check=False)
sys.stdout.buffer.write(result.stdout)
sys.exit(result.returncode)
""", encoding="utf-8")
        run("scrubbed-scoped-warning", "--host", str(failed_host), "--maximum-states", "1", "--policy", "warn",
            stop="stateLimit", diagnostic=r"warning: Ticket Office oneSeat: exact completion evidence is incomplete")
        run("scrubbed-anticipated-warning", "--host", str(failed_host), "--reserve-first", "false", "--expect", "violated",
            stop="counterexample", observed="violated", expected="violated",
            diagnostic=r"warning: Ticket Office oneSeat: exact completion evidence is incomplete")
        if args.manifest:
            check_cache(temp, args, run)


def check_cache(temp, args, run):
    cache = temp / "entries"
    flags = ["--manifest", str(args.manifest.resolve()), "--cache", str(cache)]
    expectation = {"stop": "exhausted", "observed": "satisfied"}
    cold = run("cold", *flags, **expectation)
    warm = run("unchanged", *flags, source="reused", **expectation)
    require(cold == warm, "The cache changed the original run or its evidence")
    unrelated = temp / "README.md"
    unrelated.write_text("An edit outside the declared build inputs.\n", encoding="utf-8")
    require(run("unrelated-file", *flags, source="reused", **expectation) == cold, "Unrelated bytes prevented reuse")

    forced = run("forced-fresh", *flags, "--fresh", **expectation)
    require(cold["origin"]["runID"] != forced["origin"]["runID"], "Forced fresh reused the old run ID")
    require(result_without_origin(forced) == result_without_origin(cold), "Reused evidence disagreed with a real run")
    entries = list(cache.glob("*.json"))
    require(len(entries) == 1, "Expected one complete local cache entry")
    entries[0].write_text('{"payload":', encoding="utf-8")
    recovered = run("truncated-cache", *flags, **expectation)
    require(result_without_origin(recovered) == result_without_origin(forced), "Truncation changed the real outcome")
    require(recovered["origin"]["runID"] != forced["origin"]["runID"], "Truncation was treated as a hit")

    check_pending_publication(temp, args.host.resolve(), run, flags, cache)

    for name in ("warm-regression", "failed-check-repeated"):
        violation = run(name, *flags, "--reserve-first", "false", status=1, stop="counterexample", observed="violated")
        require(violation["counterexample"]["publicSendReplay"], "The stale pass hid the real public replay")
    fingerprint = run("changed-comparison", *flags, "--comparison", "fingerprint64", **expectation,
                      diagnostic=r"warning: .*fingerprint")
    require(fingerprint["scope"]["comparison"] == "fingerprint64", "Changed comparison policy did not reach the checker")
    run("changed-budget", *flags, "--maximum-states", "1", stop="stateLimit")
    run("changed-selection", *flags, "--expect", "violated", status=1, expected="violated", **expectation)
    run("changed-tool-identity", *flags, "--tool-version", "cache-control=changed", **expectation)
    if args.changed_host:
        changed = ["--host", str(args.changed_host.resolve()), "--manifest", str(args.changed_manifest.resolve()),
                   "--cache", str(cache)]
        broken = run("authored-guard-removed", *changed, status=1, stop="counterexample", observed="violated")
        # A forced run withdraws every entry of its cache. This one uses its own, so the original entry stays.
        reference = run("authored-guard-removed-forced", *changed, "--cache", str(temp / "reference"), "--fresh", status=1, stop="counterexample",
                        observed="violated")
        require(result_without_origin(broken) == result_without_origin(reference), "Changed host disagreed with a real run")
        require(broken["request"]["compilationIdentity"] != cold["request"]["compilationIdentity"],
                "The removed guard did not change the compiled model identity")
    require(run("original-still-warm", *flags, source="reused", **expectation) == recovered,
            "Another request replaced the original cached origin")


def check_pending_publication(temp, host, run, flags, cache):
    existing = {entry.name for entry in cache.glob("*.json")}
    controls = (
        ("terminated-after-check", "os.kill(os.getpid(), signal.SIGTERM)", r"error: .*stopped with signal", 1, None),
        ("timed-out-after-check", 'os.execv("/bin/sleep", ["sleep", "60"])', r"warning: .*timed out", 0, "timeout"),
        ("corrupt-staged-envelope", 'envelope = json.loads(pending.read_bytes())\n'
         'envelope["checksum"] = "0" * 64\npending.write_text(json.dumps(envelope))\nprint(json.dumps(output))',
         r"error: .*pending cache file differs from the returned receipt", 1, None),
        ("changed-receipt", 'output["receipt"]["summary"] = "Altered summary"\nprint(json.dumps(output))',
         r"error: .*pending cache file differs from the returned receipt", 1, None),
        ("wrong-request", 'output["receipt"]["request"]["configuration"][0]["value"]["value"] = False\n'
         'output.pop("stagedEntry")\nprint(json.dumps(output))',
         r"error: .*checker receipt does not match the invocation", 1, None),
        ("wrong-disposition", 'output["severity"] = "warning"\noutput.pop("stagedEntry")\nprint(json.dumps(output))',
         r"error: .*checker disposition disagrees", 1, None),
        ("inexact-traversal", 'output["receipt"]["scope"]["traversal"]["exclusions"]["actionCandidates"] = 1\n'
         'output.pop("stagedEntry")\nprint(json.dumps(output))',
         r"error: .*completed checker traversal lacks exact completion evidence", 1, None),
        ("wrong-evidence-source", 'output["source"] = "reused"\nprint(json.dumps(output))',
         r"error: .*unexpected reused checker evidence", 1, None),
    )
    for name, end, diagnostic, status, stop in controls:
        wrapper = temp / name
        marker = temp / f"{name}.staged"
        wrapper.write_text(f"""#!/usr/bin/env python3
import json
import os
from pathlib import Path
import signal
import subprocess
import sys

request = sys.stdin.buffer.read()
child = subprocess.run([{str(host)!r}], input=request, capture_output=True, check=False)
if child.returncode != 0:
    sys.stderr.buffer.write(child.stderr)
    sys.exit(2)
output = json.loads(child.stdout)
stage = Path(json.loads(request)["stagingDirectory"])
pending = stage / output["stagedEntry"]
if not pending.is_file():
    sys.exit(3)
Path({str(marker)!r}).touch()
{end}
""", encoding="utf-8")
        wrapper.chmod(0o700)
        run(name, *flags, "--maximum-states", "31", "--host", str(wrapper), status=status, stop=stop, diagnostic=diagnostic)
        require(marker.exists(), f"{name}: the real checker never staged its completed receipt")
        require({entry.name for entry in cache.glob("*.json")} == existing,
                f"{name}: an unaccepted checker result became reusable")
    run("same-request-after-rejected-publication", *flags, "--maximum-states", "31", stop="exhausted", observed="satisfied")


if __name__ == "__main__":
    main()
