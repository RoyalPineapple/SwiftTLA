#!/usr/bin/env python3
"""Build the client. With --verify, also build its check host and run the selected check."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

CLIENT = Path(__file__).resolve().parent
SCRATCH = CLIENT / ".build"
# The macro host links these. A change here can alter a model whose own file is unchanged.
EXPANSION_INPUTS = ("Dependencies", "Sources/TicketBookingPlugin")


def output(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()


def source_files(checkout):
    roots = {"client": (CLIENT, ("Package.swift", "Package.resolved", "Sources", "Dependencies")),
             "SwiftTLA": (checkout, ("Package.swift", "Package.resolved", "Sources"))}
    files = {}
    for role, (root, entries) in roots.items():
        for entry in entries:
            path = root / entry
            for file in [path] if path.is_file() else sorted(path.rglob("*")):
                if file.is_file() and ".build" not in file.relative_to(root).parts:
                    files[f"{role}/{file.relative_to(root)}"] = str(file)
    return files


def discard_stale_expansions(files, identity):
    """SwiftPM does not always expand an unchanged model again when its macro host changes."""
    digest = hashlib.sha256(json.dumps(identity).encode("utf-8"))
    for role in sorted(files):
        if role.startswith("SwiftTLA/") or role.startswith(tuple(f"client/{entry}/" for entry in EXPANSION_INPUTS)):
            digest.update(role.encode("utf-8") + b"\0" + hashlib.sha256(Path(files[role]).read_bytes()).digest())
    record = CLIENT / ".expansion-inputs"
    if SCRATCH.exists() and (not record.is_file() or record.read_text(encoding="utf-8") != digest.hexdigest()):
        print("note: macro inputs changed, so the client is built again from the start", file=sys.stderr)
        shutil.rmtree(SCRATCH)
    record.write_text(digest.hexdigest(), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--product", default="ticket-office-client")
    parser.add_argument("--verify", action="store_true", help="opt in to the Ticket Office check")
    parser.add_argument("--policy", choices=("warn", "strict"), default="strict")
    parser.add_argument("--maximum-states", default="32")
    parser.add_argument("--timeout", default="60")
    parser.add_argument("--jobs", default="1")
    args = parser.parse_args()

    checkout = Path(os.environ["SWIFTTLA_PACKAGE_PATH"]).resolve()
    flags = ["--configuration", "debug", "-Xswiftc", "-warnings-as-errors"]
    options = ["--package-path", str(CLIENT), "--scratch-path", str(SCRATCH), "--disable-automatic-resolution",
               "-j", args.jobs, *flags]
    swift = output("swift", "--version")
    files = source_files(checkout)
    discard_stale_expansions(files, [swift, flags])

    products = [args.product] + (["ticket-office-build-check"] if args.verify else [])
    for product in products:
        status = subprocess.run(["swift", "build", *options, "--product", product], stdout=sys.stderr, check=False).returncode
        if status != 0:
            return status
    if not args.verify:
        return 0

    target = json.loads(output("swift", "-print-target-info"))["target"]["triple"]
    manifest = CLIENT / ".check-inputs.json"
    manifest.write_text(json.dumps({"target": target, "compilerFlags": flags, "files": files, "environmentKeys": []},
                                   indent=1, sort_keys=True), encoding="utf-8")
    host = Path(output("swift", "build", *options, "--show-bin-path")) / "ticket-office-build-check"
    return subprocess.run([
        sys.executable, str(CLIENT / "Tools/run-ticket-office-build-check.py"), "--host", str(host),
        "--tool-version", f"swift={swift}", "--policy", args.policy, "--maximum-states", args.maximum_states,
        "--timeout", args.timeout, "--manifest", str(manifest), "--cache", str(CLIENT / ".check-cache")
    ], check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
