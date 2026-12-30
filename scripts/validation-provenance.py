#!/usr/bin/env python3
"""Bind a validator and its retained evidence to the compiler that produced it."""

import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile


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


def relative(name):
    path = Path(name)
    require(path.parts and not path.is_absolute() and ".." not in path.parts and str(path) == name,
            f"unsafe comparison path: {name}")
    return path


def comparison_inputs(binary, root, staging=None):
    """Follow the executable's selected inputs and their authenticated output lists only."""
    selected = json.loads(command(str(binary.resolve()), "comparison-inputs"))
    require(isinstance(selected, dict) and selected, "validator selected no comparison inputs")
    root = root.resolve(strict=True)
    files = {}

    def read(path, expected):
        item = root / path
        require(item.resolve() == item and item.is_file(), f"expected regular comparison file: {path}")
        data = item.read_bytes()
        require(hashlib.sha256(data).hexdigest() == expected, f"comparison digest differs: {path}")
        files[str(path)] = expected
        if staging:
            destination = staging / path
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(data)
        return data

    for name, expected in selected.items():
        path = relative(name)
        require(name.endswith(".checked.json"), f"unexpected comparison input: {name}")
        artifact = json.loads(read(path, expected))
        outputs = artifact.get("outputs")
        require(isinstance(outputs, dict) and outputs, f"missing formal output list: {name}")
        for output, value in outputs.items():
            read(path.parent / relative(output), value)

    if staging is None:
        # Only check the host's private copy. Never search SwiftPM's workspace for products.
        entries = {}
        for name in files:
            path = Path(name)
            while path.parts:
                entries.setdefault(path.parent, set()).add(path.name)
                path = path.parent
        for parent, names in entries.items():
            require({item.name for item in (root / parent).iterdir()} == names,
                    f"unexpected comparison files in {parent}")
    return hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()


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
    comparisons = binary.with_name("comparisons")
    require(comparisons.resolve() == Path(os.environ["SWIFTTLA_COMPARISON_ROOT"]).resolve()
            and not comparisons.is_symlink(), "wrong validator comparison root")
    revision = command("git", "rev-parse", "HEAD")
    require(revision == os.environ["SWIFT_TLA_SHA"], "validator checkout differs")
    if operation == "seal":
        receipt.unlink(missing_ok=True)
        compiler = json.loads(Path(paths[1]).read_text())
        require(all(compiler[key] == value for key, value in host().items()), "compiler host differs")
        require(compiler["toolchainKey"] == os.environ["VALIDATOR_TOOLCHAIN_KEY"] == toolchain_key(compiler),
                "validator toolchain differs")
        require(not comparisons.exists(), "comparison destination already exists")
        with tempfile.TemporaryDirectory(dir=binary.parent) as temp:
            staging = Path(temp) / "comparisons"
            comparison_key = comparison_inputs(binary, Path.cwd(), staging)
            staging.rename(comparisons)
        dump(receipt, {
            **compiler,
            "binarySHA256": digest(binary),
            "inputsKey": os.environ["VALIDATOR_INPUTS_KEY"],
            "comparisonSHA256": comparison_key,
            "producerSHA": revision,
            "originRunID": os.environ["GITHUB_RUN_ID"],
            "originAttempt": os.environ["GITHUB_RUN_ATTEMPT"],
        })
    else:
        require(operation == "verify", "expected compiler, seal, verify or verify-graph")
    origin = json.loads(receipt.read_text())
    require(all(origin[key] == value for key, value in host().items()), "validator host differs")
    require(origin["toolchainKey"] == os.environ["VALIDATOR_TOOLCHAIN_KEY"] == toolchain_key(origin),
            "validator toolchain differs")
    require(origin["producerSHA"] == revision, "validator revision differs")
    require(origin["inputsKey"] == os.environ["VALIDATOR_INPUTS_KEY"], "validator inputs differ")
    require(origin["binarySHA256"] == digest(binary), "validator digest differs")
    if operation == "verify":
        require(comparisons.is_dir(), "missing validator comparisons")
        require(origin.get("comparisonSHA256") == comparison_inputs(binary, comparisons),
                "validator comparison inventory differs")


if __name__ == "__main__":
    main()
