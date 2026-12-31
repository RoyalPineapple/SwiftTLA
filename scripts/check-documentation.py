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
from urllib.parse import unquote

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/"
GETTING_STARTED = "Documentation/GettingStarted.md"
SAVE_BADGE_TESTS = (
    "Tests/Fixtures/GeneratedMachineDocumentation/Tests/GeneratedMachineDocumentationTests/SaveBadgeWalkthroughTests.swift"
)
SAVE_BADGE_TEST_EXAMPLES = ("save-badge-exploration", "save-badge-regression")
EXAMPLES = {
    "Documentation/AuthoringGuide.md": {"seat-invariants": "Seat.swift"},
    GETTING_STARTED: {
        "save-badge-model": "SaveBadge.swift",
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
LINKED_DOCUMENTS = ["README.md"] + sorted(
    path.relative_to(ROOT)
    for pattern in ("Documentation/*.md", "Documentation/TheInfiniteDeli/*.md", "Sources/*/*.docc/*.md")
    for path in ROOT.glob(pattern)
)

failures = []


def snippet(identifier, text, language="swift"):
    marker = text.find(f"**Example ID:** `{identifier}`")
    if marker < 0:
        return None
    fence = f"```{language}"
    opening = text.find(fence, marker)
    if opening < 0:
        return None
    start = opening + len(fence)
    closing = text.find("```", start)
    if closing < 0:
        return None
    return text[start:closing].strip("\n")


def check_example(document, identifier, actual, expected, source):
    if actual is None:
        failures.append(f"{document}: no Swift example with Example ID `{identifier}`")
    elif actual != expected:
        failures.append(f"{document}: example `{identifier}` differs from {source}")


def anchors(text):
    found = set(re.findall(r'^<a id="([^"]+)"></a>$', text, re.MULTILINE))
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
        check_example(document, identifier, snippet(identifier, text), expected, SOURCES + source)

guide = (ROOT / GETTING_STARTED).read_text(encoding="utf-8")
save_badge_tests = (ROOT / SAVE_BADGE_TESTS).read_text(encoding="utf-8")
for identifier in SAVE_BADGE_TEST_EXAMPLES:
    _, begin, tail = save_badge_tests.partition(f"// BEGIN {identifier}\n")
    expected, end, _ = tail.partition(f"\n// END {identifier}")
    if not begin or not end:
        failures.append(f"{SAVE_BADGE_TESTS}: missing fixture region for `{identifier}`")
    else:
        check_example(GETTING_STARTED, identifier, snippet(identifier, guide), expected, SAVE_BADGE_TESTS)

broken = (ROOT / SOURCES / "SaveBadge.swift").read_text(encoding="utf-8")
repaired_source = SOURCES + "RepairedSaveBadge.swift"
repaired = (ROOT / repaired_source).read_text(encoding="utf-8")
repair = (snippet("save-badge-repair", guide, "diff") or "").splitlines()
if len(repair) != 2 or not (repair[0].startswith("-") and repair[1].startswith("+")):
    failures.append(f"{GETTING_STARTED}: expected a one-line diff with Example ID `save-badge-repair`")
else:
    previous, replacement = repair[0][1:] + "\n", repair[1][1:] + "\n"
    if broken.count(previous) != 1 or broken.count("struct SaveBadge {") != 1:
        failures.append(f"{GETTING_STARTED}: the documented repair must match one line of SaveBadge.swift")
    elif broken.replace(previous, replacement).replace("struct SaveBadge {", "struct RepairedSaveBadge {") != repaired:
        failures.append(f"{GETTING_STARTED}: the documented repair differs from {repaired_source}")

for document in LINKED_DOCUMENTS:
    path = ROOT / document
    for destination in re.findall(r"\]\(([^)]+)\)", path.read_text(encoding="utf-8")):
        if destination.startswith("http"):
            continue
        file_part, _, anchor = destination.partition("#")
        target = path if destination.startswith("#") else path.parent / unquote(file_part)
        if not target.exists():
            failures.append(f"{document}: link to a missing document: {destination}")
        elif anchor and target.suffix == ".md" and anchor not in anchors(target.read_text(encoding="utf-8")):
            failures.append(f"{document}: link to a missing heading: {destination}")

for failure in failures:
    print(failure, file=sys.stderr)
if failures:
    sys.exit(1)
count = sum(map(len, EXAMPLES.values())) + len(SAVE_BADGE_TEST_EXAMPLES) + 1
print(f"documentation: {count} examples and local guide links are consistent")
