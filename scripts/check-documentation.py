#!/usr/bin/env python3
"""Checks the prose documentation against the repository.

1. Each Swift example with an "Example ID" in README.md and
   Documentation/GeneratedMachines.md equals its source file in the
   GeneratedMachineDocumentation package, which CI compiles and tests.
2. Each local link in Documentation/GeneratedMachines.md points at an existing
   file and, when it names one, an existing heading.

Run from anywhere: python3 scripts/check-documentation.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/"
EXAMPLES = {
    "README.md": {
        "readme-draft-save-walkthrough": "DraftSaveWalkthrough.swift",
        "readme-independent-counter": "IndependentCounter.swift",
        "readme-sequential-counter": "SequentialCounter.swift",
        "readme-clock-model": "READMEClockModel.swift",
        "readme-clock-swiftui": "READMEClockView.swift",
    },
    "Documentation/GeneratedMachines.md": {
        "generated-machine-bounded-model": "BoundedCounter.swift",
        "generated-machine-direct-action": "DirectAction.swift",
        "generated-machine-swiftui": "CounterView.swift",
        "generated-machine-actor": "ActorAccess.swift",
        "generated-machine-testing": "GeneratedMachineTests.swift",
    },
}
LINKED_DOCUMENTS = ["Documentation/GeneratedMachines.md", "Documentation/DraftSaveWalkthrough.md", "Documentation/Adoption.md"]

failures = []


def snippet(identifier, text):
    marker = text.find(f"**Example ID:** `{identifier}`")
    if marker < 0:
        return None
    opening = text.find("```swift", marker)
    if opening < 0:
        return None
    start = opening + len("```swift")
    closing = text.find("```", start)
    if closing < 0:
        return None
    return text[start:closing].strip("\n")


def anchors(text):
    found = set()
    for line in text.split("\n"):
        if not line.startswith("#"):
            continue
        title = line.lstrip("#").strip()
        if title:
            kept = "".join(c for c in title.lower() if c.isalnum() or c in " -")
            found.add(kept.replace(" ", "-"))
    return found


for document, examples in EXAMPLES.items():
    text = (ROOT / document).read_text(encoding="utf-8")
    for identifier, source in examples.items():
        expected = (ROOT / SOURCES / source).read_text(encoding="utf-8").strip("\n")
        actual = snippet(identifier, text)
        if actual is None:
            failures.append(f"{document}: no Swift example with Example ID `{identifier}`")
        elif actual != expected:
            failures.append(f"{document}: example `{identifier}` differs from {SOURCES}{source}")

for document in LINKED_DOCUMENTS:
    path = ROOT / document
    for line in path.read_text(encoding="utf-8").split("\n"):
        match = re.search(r"\]\(([^)]*)\)", line)
        if not match or match.group(1).startswith("http"):
            continue
        destination = match.group(1)
        file_part, _, anchor = destination.partition("#")
        target = path if destination.startswith("#") else path.parent / file_part
        if not target.exists():
            failures.append(f"{document}: link to a missing document: {destination}")
        elif anchor and anchor not in anchors(target.read_text(encoding="utf-8")):
            failures.append(f"{document}: link to a missing heading: {destination}")

for failure in failures:
    print(failure, file=sys.stderr)
if failures:
    sys.exit(1)
print(f"documentation: {sum(map(len, EXAMPLES.values()))} examples and the guide's local links are consistent")
