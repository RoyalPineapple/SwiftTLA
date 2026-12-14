#!/usr/bin/env python3
"""Prepare the standalone Draft Save iOS client at one published SwiftTLA commit."""

import argparse
from pathlib import Path
import re
import runpy
import subprocess


FIXTURE = "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation"
EXAMPLE = "Examples/DraftSaveiOS"
SOURCE_FILES = {
    "LICENSE": "LICENSE",
    "Sources/DraftSave.swift": f"{FIXTURE}/DraftSave.swift",
    "Sources/DraftSaveClient.swift": f"{FIXTURE}/DraftSaveClient.swift",
    "Sources/DraftSaveWalkthrough.swift": f"{FIXTURE}/DraftSaveWalkthrough.swift",
    "Sources/DraftSaveDemoApp.swift": f"{EXAMPLE}/Sources/DraftSaveDemoApp.swift",
    "UITests/DraftSaveDemoUITests.swift": f"{EXAMPLE}/UITests/DraftSaveDemoUITests.swift",
    "mise.toml": "Examples/ApplePlatformExamples/Apps/mise.toml",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", help="full lowercase Git SHA of the candidate")
    parser.add_argument("directory", type=Path, help="new iOS client directory")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision):
        parser.error("revision must be a full lowercase 40-character Git SHA")
    git = runpy.run_path(str(Path(__file__).with_name("prepare-remote-client.py")))["git"]
    try:
        if git("rev-parse", "--verify", f"{args.revision}^{{commit}}").decode().strip() != args.revision:
            raise ValueError("the revision must identify a commit")
        sources = {
            target: git("show", f"{args.revision}:{source}")
            for target, source in SOURCE_FILES.items()
        }
        project = git("show", f"{args.revision}:{EXAMPLE}/Project.swift")
        placeholder = b"SWIFTTLA_REHEARSAL_REVISION"
        if project.count(placeholder) != 1:
            raise ValueError("the project must declare exactly one revision placeholder")
        sources["Project.swift"] = project.replace(placeholder, args.revision.encode())
        args.directory.mkdir()
        for name, contents in sources.items():
            path = args.directory / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(contents)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")
    print(f"Prepared {args.directory.resolve()} for SwiftTLA {args.revision}")


if __name__ == "__main__":
    main()
