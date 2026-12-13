#!/usr/bin/env python3
"""Bind a validator and its retained evidence to the compiler that produced it."""

import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import sys


def digest(path):
    value = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def host():
    return {
        "os": platform.system(),
        "arch": {"aarch64": "arm64", "amd64": "x86_64"}.get(platform.machine(), platform.machine()),
    }


def toolchain_key(record):
    identity = {key: record[key] for key in ("os", "arch", "swift")}
    platform_key = "xcode" if identity["os"] == "Darwin" else "release"
    identity[platform_key] = record[platform_key]
    return hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def dump(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


def verify_graph(case_id, oracle, generated=None):
    """Check the original graph and process before restoring omitted comparison bytes."""
    manifest = oracle / "oracle.json"
    report = json.loads(manifest.read_bytes())
    require(report.get("schema") == "swifttla.generated-tlc-oracle"
            and report.get("caseID") == case_id and report.get("graphComplete") is True,
            "wrong or incomplete generated oracle")
    capture = report.get("capture")
    require(isinstance(capture, dict), "generated oracle has no capture digests")
    for filename, key in (("tlc-process.json", "processSHA256"), ("graph-events.bin.gz", "graphSHA256")):
        path = oracle / "tlc-graph" / filename
        require(path.is_file() and not path.is_symlink(), f"expected regular {filename}")
        require(digest(path) == capture.get(key), f"generated oracle digest differs for {filename}")
    if generated is not None:
        require((generated / "oracle.json").read_bytes() == manifest.read_bytes(),
                "cached comparison refers to another oracle")
        require(digest(generated / "tlc-process.json") == capture["processSHA256"],
                "cached comparison refers to another TLC process")


def main():
    operation, *paths = sys.argv[1:]
    if operation == "verify-graph":
        case_id, *directories = paths
        verify_graph(case_id, *map(Path, directories))
        return
    if operation == "compiler":
        compiler = host()
        if compiler["os"] == "Darwin":
            compiler["swift"] = command("xcrun", "swift", "--version")
            compiler["xcode"] = command("xcodebuild", "-version")
        else:
            os.environ.pop("DEVELOPER_DIR", None)
            compiler["swift"] = command("swift", "--version")
            compiler["release"] = platform.freedesktop_os_release()["VERSION_ID"]
        compiler["toolchainKey"] = toolchain_key(compiler)
        dump(Path(paths[0]), compiler)
        print(compiler["toolchainKey"])
        return

    binary = Path(paths[0])
    receipt = binary.with_name("validator-origin.json")
    if operation == "seal":
        compiler = json.loads(Path(paths[1]).read_text())
        require(all(compiler[key] == value for key, value in host().items()), "compiler host differs")
        dump(receipt, {
            **compiler,
            "binarySHA256": digest(binary),
            "inputsKey": os.environ["VALIDATOR_INPUTS_KEY"],
            "producerSHA": command("git", "rev-parse", "HEAD"),
            "originRunID": os.environ["GITHUB_RUN_ID"],
            "originAttempt": os.environ["GITHUB_RUN_ATTEMPT"],
        })
    else:
        require(operation == "verify", "expected compiler, seal, verify or verify-graph")
    origin = json.loads(receipt.read_text())
    require(all(origin[key] == value for key, value in host().items()), "validator host differs")
    require(origin["toolchainKey"] == os.environ["VALIDATOR_TOOLCHAIN_KEY"] == toolchain_key(origin),
            "validator toolchain differs")
    if inputs := os.environ.get("VALIDATOR_INPUTS_KEY"):
        require(origin["inputsKey"] == inputs, "validator inputs differ")
    require(origin["binarySHA256"] == digest(binary), "validator digest differs")


if __name__ == "__main__":
    main()
