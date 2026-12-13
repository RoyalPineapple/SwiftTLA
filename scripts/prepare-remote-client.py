#!/usr/bin/env python3
"""Prepare the standalone accessory reset client or check its SwiftPM lockfile."""

import argparse
import json
import re
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = "Examples/ApplePlatformExamples"
SWIFTTLA_URL = "https://github.com/RoyalPineapple/SwiftTLA.git"
SOURCE_FILES = {
    "Sources/AccessoryPolicy/ResetPolicy.swift": "Sources/AccessoryPolicy/ResetPolicy.swift",
    "Sources/AccessoryModelPlugin/AccessoryModelPlugin.swift": "Sources/AccessoryModelPlugin/AccessoryModelPlugin.swift",
    "Sources/AccessoryReset/AccessoryResetPair.swift": "Sources/AccessoryReset/AccessoryResetPair.swift",
    "Tests/ApplePlatformExamplesTests/AccessoryResetPairTests.swift": "Tests/AccessoryResetClientTests/AccessoryResetPairTests.swift",
}


def manifest(revision):
    return f"""// swift-tools-version: 5.9

import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "AccessoryResetClient",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "{SWIFTTLA_URL}", revision: "{revision}"),
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "602.0.0")
    ],
    targets: [
        .target(name: "AccessoryPolicy", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLADeclarations", package: "SwiftTLA")
        ]),
        .macro(name: "AccessoryModelPlugin", dependencies: [
            "AccessoryPolicy",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAModelExpansion", package: "SwiftTLA"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax")
        ]),
        .target(name: "AccessoryReset", dependencies: [
            "AccessoryPolicy", "AccessoryModelPlugin",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ]),
        .testTarget(name: "AccessoryResetClientTests", dependencies: [
            "AccessoryReset", .product(name: "SwiftTLA", package: "SwiftTLA")
        ])
    ]
)
"""


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


def prepare(revision, destination):
    if git("rev-parse", "--verify", f"{revision}^{{commit}}").decode().strip() != revision:
        raise ValueError("the revision must identify a commit")
    sources = {
        target: git("show", f"{revision}:{EXAMPLE}/{source}")
        for source, target in SOURCE_FILES.items()
    }

    destination.mkdir()
    for name, content in sources.items():
        file = destination / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content)
    (destination / "Package.swift").write_text(manifest(revision), encoding="utf-8")
    print(f"Prepared {destination.resolve()} for SwiftTLA {revision} from {SWIFTTLA_URL}")


def verify(revision, destination):
    lockfile = destination / "Package.resolved"
    pins = json.loads(lockfile.read_text(encoding="utf-8")).get("pins", [])
    for pin in pins:
        if pin.get("kind") != "remoteSourceControl" or not pin.get("location", "").startswith("https://"):
            raise ValueError(f"{lockfile} contains a non-HTTPS Git dependency")

    matches = [pin for pin in pins if pin.get("identity") == "swifttla"]
    if len(matches) != 1 or matches[0].get("location") != SWIFTTLA_URL:
        raise ValueError(f"{lockfile} must contain exactly one SwiftTLA pin from {SWIFTTLA_URL}")
    state = matches[0].get("state", {})
    if state.get("revision") != revision or state.get("version") is not None or state.get("branch") is not None:
        raise ValueError(f"expected only SwiftTLA revision {revision}, found {state}")
    print(f"Verified {lockfile}: SwiftTLA {revision} from {SWIFTTLA_URL}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="full lowercase Git SHA of the candidate")
    parser.add_argument("directory", type=Path, help="new client directory, or existing client for --verify")
    parser.add_argument("--verify", action="store_true", help="check the resolved commit")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision):
        parser.error("revision must be a full lowercase 40-character Git SHA")
    try:
        if args.verify:
            verify(args.revision, args.directory)
        else:
            prepare(args.revision, args.directory)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
