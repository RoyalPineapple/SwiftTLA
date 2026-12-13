#!/usr/bin/env python3
"""Prepare clean remote SwiftPM clients for the historical clock and its migration."""

import argparse
from pathlib import Path
import re
import runpy
import subprocess


PRIOR_TAG = "0.1.0"
PRIOR_REVISION = "610283d522ee7fc42a8bad3a7c8397cdfdebac87"
CLOCK = "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/READMEClockModel.swift"


def manifest(url, revision):
    return f"""// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "ClockMigrationClient",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "{url}", revision: "{revision}")],
    targets: [
        .target(name: "ClockFeature", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ]),
        .testTarget(name: "ClockMigrationTests", dependencies: ["ClockFeature"])
    ]
)
"""


def test_source(machine_type, send_lines):
    return f"""import ClockFeature
import XCTest

final class ClockMigrationTests: XCTestCase {{
    func testMidnightRollover() throws {{
        var clock = try {machine_type}.makeMachine(.init(hour: 23, minute: 59, second: 59))
{send_lines}
        XCTAssertEqual(after.hour, 0)
        XCTAssertEqual(after.minute, 0)
        XCTAssertEqual(after.second, 0)
    }}
}}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="full lowercase Git SHA of the candidate")
    parser.add_argument("directory", type=Path, help="new directory for both independent clients")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision) or args.revision == PRIOR_REVISION:
        parser.error("revision must be the full lowercase SHA of a distinct candidate commit")

    remote = runpy.run_path(str(Path(__file__).with_name("prepare-remote-client.py")))
    git, url = remote["git"], remote["SWIFTTLA_URL"]
    try:
        if git("rev-parse", "--verify", f"refs/tags/{PRIOR_TAG}^{{commit}}").decode().strip() != PRIOR_REVISION:
            raise ValueError(f"tag {PRIOR_TAG} must identify commit {PRIOR_REVISION}")
        if git("rev-parse", "--verify", f"{args.revision}^{{commit}}").decode().strip() != args.revision:
            raise ValueError("the candidate revision must identify a commit")

        selections = [
            ("Prior", PRIOR_REVISION, "ClockModel", "        let after = try clock.send(.tick).after"),
            ("Current", args.revision, "ClockModel.Machine", "        try clock.send(.tick)\n        let after = clock.state"),
        ]
        clock_sources = {revision: git("show", f"{revision}:{CLOCK}") for _, revision, _, _ in selections}
        args.directory.mkdir()
        for name, revision, machine_type, send_lines in selections:
            client = args.directory / name
            files = {
                "Package.swift": manifest(url, revision).encode(),
                "Sources/ClockFeature/ClockModel.swift": clock_sources[revision],
                "Tests/ClockMigrationTests/ClockMigrationTests.swift": test_source(machine_type, send_lines).encode(),
            }
            for relative_path, contents in files.items():
                path = client / relative_path
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(contents)
            print(f"Prepared {client.resolve()} for SwiftTLA {revision}")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
