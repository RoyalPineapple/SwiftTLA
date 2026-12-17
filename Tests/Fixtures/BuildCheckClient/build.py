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
# A plain `swift build` writes .build without a record of its macro inputs, so this command keeps its own folder.
SCRATCH = CLIENT / ".check-build"
RECORD = CLIENT / ".expansion-inputs"
# The macro host links these. A change here can alter a model whose own file is unchanged.
EXPANSION_INPUTS = ("SwiftTLA/", "client/Package.swift", "client/Package.resolved", "client/Dependencies/",
                    "client/Sources/TicketBookingPlugin/")


def output(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()


def source_files(checkout):
    roots = {"client": (CLIENT, ("Package.swift", "Package.resolved", "Sources", "Dependencies")),
             "SwiftTLA": (checkout, ("Package.swift", "Package.resolved", "Sources"))}
    files = {}
    for role, (root, entries) in roots.items():
        for entry in entries:
            path = root / entry
            for file in [path, *sorted(path.rglob("*"))]:
                if ".build" in file.relative_to(root).parts:
                    continue
                if file.is_symlink() and file.is_dir():
                    # The search does not enter a linked directory, so its files would be missing from the inputs.
                    raise SystemExit(f"error: {file} is a link to a directory. Put the sources there instead.")
                if file.is_file():
                    files[f"{role}/{file.relative_to(root)}"] = str(file)
    return files


def expansion_inputs(files, identity):
    """The digest of everything the macro host is built from, and the times at which those files last changed."""
    digest = hashlib.sha256(json.dumps(identity).encode("utf-8"))
    times = {}
    for role in sorted(files):
        if role.startswith(EXPANSION_INPUTS):
            times[role] = os.stat(files[role]).st_mtime_ns
            digest.update(role.encode("utf-8") + b"\0" + hashlib.sha256(Path(files[role]).read_bytes()).digest())
    return digest.hexdigest(), times


def discard_stale_expansions(digest):
    """SwiftPM does not always expand an unchanged model again when its macro host changes."""
    if SCRATCH.exists() and (not RECORD.is_file() or RECORD.read_text(encoding="utf-8") != digest):
        print("note: macro inputs changed, so the client is built again from the start", file=sys.stderr)
        shutil.rmtree(SCRATCH)
    # The record returns only after a build during which these inputs did not change.
    RECORD.unlink(missing_ok=True)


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
    inputs = expansion_inputs(source_files(checkout), [swift, flags])
    discard_stale_expansions(inputs[0])

    products = [args.product] + (["ticket-office-build-check"] if args.verify else [])
    for product in products:
        status = subprocess.run(["swift", "build", *options, "--product", product], stdout=sys.stderr, check=False).returncode
        if status != 0:
            break
    files = source_files(checkout)
    if expansion_inputs(files, [swift, flags]) != inputs:
        print("error: a macro input changed during the build, so a product can hold a stale expansion. Build again.",
              file=sys.stderr)
        return 1
    RECORD.write_text(inputs[0], encoding="utf-8")
    if status != 0 or not args.verify:
        return status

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
