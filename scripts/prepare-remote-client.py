#!/usr/bin/env python3
"""Prepare standalone SwiftPM clients and verify their remote dependency."""

import argparse
import json
import re
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = "Examples/ApplePlatformExamples"
FIXTURES = {"isolation": "IsolationClients", "export": "GeneratedMachineDocumentation"}
SWIFTTLA_URL = "https://github.com/RoyalPineapple/SwiftTLA.git"
SOURCE_FILES = {
    "Sources/AccessoryPolicy/ResetPolicy.swift": "Sources/AccessoryPolicy/ResetPolicy.swift",
    "Sources/AccessoryModelPlugin/AccessoryModelPlugin.swift": "Sources/AccessoryModelPlugin/AccessoryModelPlugin.swift",
    "Sources/AccessoryReset/AccessoryResetPair.swift": "Sources/AccessoryReset/AccessoryResetPair.swift",
    "Tests/ApplePlatformExamplesTests/AccessoryResetPairTests.swift": "Tests/AccessoryResetClientTests/AccessoryResetPairTests.swift",
}
TICKET_OFFICE_TARGET = "Sources/TicketOfficeWalkthrough"
TICKET_OFFICE_SOURCES = (
    f"{EXAMPLE}/Sources/TicketBooking/TicketOffice.swift",
    f"{EXAMPLE}/Sources/TicketBooking/TicketPurchaseSession.swift",
    f"{EXAMPLE}/Sources/TicketBooking/TicketOfficeDemo.swift",
)
TICKET_OFFICE_TESTS_TARGET = "Tests/TicketOfficeWalkthroughTests"
TICKET_OFFICE_TESTS = ("Tests/Fixtures/TicketOfficeWalkthrough/DoubleBookingWalkthrough.swift",)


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
            "AccessoryReset",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ]),
        .target(name: "TicketOfficeWalkthrough", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ]),
        .testTarget(name: "TicketOfficeWalkthroughTests", dependencies: [
            "TicketOfficeWalkthrough",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ])
    ]
)
"""


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


def tracked_fixture_sources(revision, name):
    root = f"Tests/Fixtures/{name}/"
    paths = git("ls-tree", "-r", "-z", "--name-only", revision, "--",
                *(root + part for part in ("Package.swift", "Sources", "Tests"))).decode().split("\0")
    return {path.removeprefix(root): git("show", f"{revision}:{path}") for path in paths if path}


def prepare(revision, destination, fixture="accessory"):
    if git("rev-parse", "--verify", f"{revision}^{{commit}}").decode().strip() != revision:
        raise ValueError("the revision must identify a commit")
    if fixture == "accessory":
        sources = {
            target: git("show", f"{revision}:{EXAMPLE}/{source}")
            for source, target in SOURCE_FILES.items()
        }
        for source in TICKET_OFFICE_SOURCES:
            sources[f"{TICKET_OFFICE_TARGET}/{Path(source).name}"] = git("show", f"{revision}:{source}")
        for source in TICKET_OFFICE_TESTS:
            sources[f"{TICKET_OFFICE_TESTS_TARGET}/{Path(source).name}"] = git("show", f"{revision}:{source}")
        sources["Package.swift"] = manifest(revision).encode()
    else:
        sources = tracked_fixture_sources(revision, FIXTURES[fixture])
        if "Package.swift" not in sources or not any(path.startswith("Tests/") for path in sources):
            raise ValueError(f"the {fixture} fixture is incomplete at {revision}")

    sources["LICENSE"] = git("show", f"{revision}:LICENSE")
    destination.mkdir()
    for name, content in sources.items():
        file = destination / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content)
    print(f"Prepared {destination.resolve()} for SwiftTLA {revision} from {SWIFTTLA_URL}")


def verify_checkout(revision, checkout):
    def checkout_git(*args):
        return subprocess.check_output(["git", "-C", str(checkout), *args], text=True).strip()

    if Path(checkout_git("rev-parse", "--show-toplevel")).resolve() != checkout.resolve():
        raise ValueError(f"{checkout} is not the root of the SwiftPM checkout")
    actual_revision = checkout_git("rev-parse", "HEAD")
    if actual_revision != revision:
        raise ValueError(f"{checkout} is at {actual_revision}, expected {revision}")
    if checkout_git("status", "--porcelain"):
        raise ValueError(f"{checkout} contains local changes")


def verify(revision, destination, checkout=None, unchanged_lockfile=None):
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
    if unchanged_lockfile is not None and lockfile.read_bytes() != unchanged_lockfile.read_bytes():
        raise ValueError(f"{lockfile} changed since resolution")
    if checkout is not None:
        verify_checkout(revision, checkout)
        print(f"Verified clean SwiftTLA checkout {checkout} at {revision}")
    print(f"Verified {lockfile}: SwiftTLA {revision} from {SWIFTTLA_URL}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="full lowercase Git SHA of the candidate")
    parser.add_argument("directory", type=Path, help="new client directory, or existing client for --verify")
    parser.add_argument("--fixture", choices=("accessory", *FIXTURES), default="accessory",
                        help="which standalone client to prepare")
    parser.add_argument("--verify", action="store_true", help="check the resolved commit")
    parser.add_argument("--checkout", type=Path, help="also verify the actual SwiftPM checkout with --verify")
    parser.add_argument("--unchanged-lockfile", type=Path, help="compare the retained pre-build lock with --verify")
    args = parser.parse_args()
    if not args.verify and (args.checkout is not None or args.unchanged_lockfile is not None):
        parser.error("--checkout and --unchanged-lockfile require --verify")
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision):
        parser.error("revision must be a full lowercase 40-character Git SHA")
    try:
        if args.verify:
            verify(args.revision, args.directory, checkout=args.checkout, unchanged_lockfile=args.unchanged_lockfile)
        else:
            prepare(args.revision, args.directory, fixture=args.fixture)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
