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


def client_files(git, url, revision):
    def blob(directory, name):
        return git("show", f"{revision}:{directory}/{name}")

    test_import = b"@testable import PlainDraftReducer\n"
    original = {
        "Package.swift": manifest(),
        "Sources/PlainDraftReducer/PlainDraftReducer.swift": blob(TESTS, "PlainDraftReducer.swift"),
        "Tests/PlainDraftReducerTests/PlainDraftReducerTests.swift": test_import
        + blob(TESTS, "PlainDraftReducerTests.swift"),
    }
    overlay = {
        "Package.swift": manifest((url, revision)),
        "Sources/GeneratedMachineDocumentation/DraftSave.swift": blob(SOURCES, "DraftSave.swift"),
        "Sources/GeneratedMachineDocumentation/DraftSaveClient.swift": blob(SOURCES, "DraftSaveClient.swift"),
        "Tests/PlainDraftReducerTests/DraftSaveShadowTests.swift": test_import + blob(TESTS, "DraftSaveShadowTests.swift"),
    }
    return original, overlay


def verify_files(client, expected):
    alternate = next(client.glob("Package@swift-*.swift"), None)
    if alternate is not None:
        raise ValueError(f"unexpected version-specific manifest: {alternate.name}")
    mirrors = client / ".swiftpm/configuration/mirrors.json"
    if mirrors.exists() or mirrors.is_symlink():
        raise ValueError("unexpected client SwiftPM mirrors configuration")
    for relative_path, contents in expected.items():
        path = client / relative_path
        if not path.is_file() or path.resolve() != path or path.read_bytes() != contents:
            raise ValueError(f"{relative_path} does not match the prepared client")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="full lowercase Git SHA of the candidate")
    parser.add_argument("directory", type=Path, help="new rehearsal directory, or existing client for verification")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--verify-installed", action="store_true", help="check installed files and exact remote pin")
    modes.add_argument("--verify-removed", action="store_true", help="check restoration of the dependency-free client")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision):
        parser.error("revision must be a full lowercase 40-character Git SHA")

    remote = runpy.run_path(str(Path(__file__).with_name("prepare-remote-client.py")))
    git, url = remote["git"], remote["SWIFTTLA_URL"]
    try:
        if git("rev-parse", "--verify", f"{args.revision}^{{commit}}").decode().strip() != args.revision:
            raise ValueError("the revision must identify a commit")

        original, overlay = client_files(git, url, args.revision)
        if args.verify_installed:
            client = args.directory.resolve()
            verify_files(client, original | overlay)
            lockfile = client / "Package.resolved"
            if lockfile.is_symlink():
                raise ValueError("Package.resolved must belong to this client")
            remote["verify"](args.revision, client)
            print(f"Verified installed pilot sources and manifest at {args.revision}")
            return
        if args.verify_removed:
            client = args.directory.resolve()
            verify_files(client, original)
            for name in sorted((overlay.keys() - original.keys()) | {"Package.resolved"}):
                path = client / name
                if path.exists() or path.is_symlink():
                    raise ValueError(f"pilot file remains after removal: {name}")
            print(f"Verified dependency-free client restored at {args.revision}")
            return

        args.directory.mkdir()
        for directory, files in (("DraftSavePilot", original), ("Pilot", overlay)):
            for relative_path, contents in files.items():
                path = args.directory / directory / relative_path
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(contents)
        print(f"Prepared {args.directory.resolve()} for SwiftTLA {args.revision}")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
