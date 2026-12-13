#!/usr/bin/env python3
"""Checks the prose documentation against the repository.

1. Each indexed Swift example in the guides equals its source file in the
   GeneratedMachineDocumentation package, which CI compiles and tests.
2. Local guide links resolve to files and Markdown headings.

Run from anywhere: python3 scripts/check-documentation.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/"
EXAMPLES = {
    "Documentation/DraftSaveWalkthrough.md": {
        "draft-save-walkthrough": "DraftSaveWalkthrough.swift",
    },
    "Documentation/CounterAndClock.md": {
        "independent-counter": "IndependentCounter.swift",
        "sequential-counter": "SequentialCounter.swift",
        "clock-model": "READMEClockModel.swift",
        "clock-swiftui": "READMEClockView.swift",
    },
    "Documentation/GeneratedMachines.md": {
        "generated-machine-bounded-model": "BoundedCounter.swift",
        "generated-machine-direct-action": "DirectAction.swift",
        "generated-machine-swiftui": "CounterView.swift",
        "generated-machine-actor": "ActorAccess.swift",
        "generated-machine-testing": "GeneratedMachineTests.swift",
    },
}
LINKED_DOCUMENTS = ["Documentation/GettingStarted.md", "Documentation/Adoption.md", *EXAMPLES]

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
    for destination in re.findall(r"\]\(([^)]+)\)", path.read_text(encoding="utf-8")):
        if destination.startswith("http"):
            continue
        file_part, _, anchor = destination.partition("#")
        target = path if destination.startswith("#") else path.parent / file_part
        if target.name == "README.md":
            continue
        if not target.exists():
            failures.append(f"{document}: link to a missing document: {destination}")
        elif anchor and target.suffix == ".md" and anchor not in anchors(target.read_text(encoding="utf-8")):
            failures.append(f"{document}: link to a missing heading: {destination}")

for failure in failures:
    print(failure, file=sys.stderr)
if failures:
    sys.exit(1)
print(f"documentation: {sum(map(len, EXAMPLES.values()))} examples and local guide links are consistent")
