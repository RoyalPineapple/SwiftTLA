#!/usr/bin/env python3
"""Prepare the ordinary Draft Save client and its removable remote SwiftTLA pilot."""

import argparse
from pathlib import Path
import re
import runpy
import subprocess


FIXTURE = "Tests/Fixtures/GeneratedMachineDocumentation"
SOURCES = f"{FIXTURE}/Sources/GeneratedMachineDocumentation"
TESTS = f"{FIXTURE}/Tests/GeneratedMachineDocumentationTests"


def manifest(remote=None):
    dependency, shadow_target, shadow_test_dependency = "", "", ""
    if remote:
        url, revision = remote
        dependency = f'    dependencies: [.package(url: "{url}", revision: "{revision}")],\n'
        shadow_target = """        .target(name: "GeneratedMachineDocumentation", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ]),
"""
        shadow_test_dependency = ', "GeneratedMachineDocumentation", .product(name: "SwiftTLA", package: "SwiftTLA")'
    return f"""// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "DraftSavePilot",
    platforms: [.macOS(.v14)],
{dependency}    targets: [
        .target(name: "PlainDraftReducer"),
{shadow_target}        .testTarget(name: "PlainDraftReducerTests", dependencies: ["PlainDraftReducer"{shadow_test_dependency}])
    ]
)
""".encode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="full lowercase Git SHA of the candidate")
    parser.add_argument("directory", type=Path, help="new directory for the client and pilot overlay")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision):
        parser.error("revision must be a full lowercase 40-character Git SHA")

    remote = runpy.run_path(str(Path(__file__).with_name("prepare-remote-client.py")))
    git, url = remote["git"], remote["SWIFTTLA_URL"]
    try:
        if git("rev-parse", "--verify", f"{args.revision}^{{commit}}").decode().strip() != args.revision:
            raise ValueError("the revision must identify a commit")

        def blob(directory, name):
            return git("show", f"{args.revision}:{directory}/{name}")

        test_import = b"@testable import PlainDraftReducer\n"
        files = {
            "DraftSavePilot/Package.swift": manifest(),
            "DraftSavePilot/Sources/PlainDraftReducer/PlainDraftReducer.swift": blob(TESTS, "PlainDraftReducer.swift"),
            "DraftSavePilot/Tests/PlainDraftReducerTests/PlainDraftReducerTests.swift": test_import
            + blob(TESTS, "PlainDraftReducerTests.swift"),
            "Pilot/Package.swift": manifest((url, args.revision)),
            "Pilot/Sources/GeneratedMachineDocumentation/DraftSave.swift": blob(SOURCES, "DraftSave.swift"),
            "Pilot/Sources/GeneratedMachineDocumentation/DraftSaveClient.swift": blob(SOURCES, "DraftSaveClient.swift"),
            "Pilot/Tests/PlainDraftReducerTests/DraftSaveShadowTests.swift": test_import
            + blob(TESTS, "DraftSaveShadowTests.swift"),
        }
        args.directory.mkdir()
        for relative_path, contents in files.items():
            path = args.directory / relative_path
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(contents)
        print(f"Prepared {args.directory.resolve()} for SwiftTLA {args.revision}")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
