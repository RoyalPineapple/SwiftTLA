"""List the mandatory ordinary-CI reference probes and verify their actual receipts."""

import argparse
from collections import Counter
from pathlib import Path
import re
import sys


def cases():
    yield ("GraphMutationTests/waterJugMutationsPreserveAllOtherGraphFacts",
           "Semantic probe · jug-graph · mutations=rejected")
    for receiver in ("protocol", "enum"):
        for corrupt, result in (("false", "completed"), ("true", "safetyViolation")):
            yield ("TransitionEffectDeliveryTests/cameraRequestParity",
                   f"Camera discard check · {receiver} · corrupt={corrupt} · TLC={result}")
    for probe, result in (("original-writer", "completed"), ("wrong-writer", "safetyViolation")):
        yield ("AuthoredReadIdentityTests/emittedActionAndReadSubstitutionAreDistinguishedByTLC",
               f"Semantic probe · {probe} · TLC={result}")
    for probe in ("success", "overflow"):
        yield ("SupersededAssignmentTests/emittedSupersededAssignmentOutcome",
               f"Semantic probe · superseded-{probe} · TLC=completed")
    yield ("DictionaryKeyExtensionTests/exportedInsertReachesTwoDistinctFormalKeys",
           "Semantic probe · two-formal-keys · TLC=completed")
    yield ("FormalUnicodeKeyTransitionTests/keepsExactUnicodeKeysInTLC",
           "Semantic probe · unicode-keys · TLC=completed")
    for probe, result in (("unicode-choice", "native=z · TLC=completed"),
                          ("unicode-choice-reversed", "TLC=safetyViolation")):
        yield ("UnicodeChoiceTests/choosesByOriginalByteOrder", f"Semantic probe · {probe} · {result}")
    for link, outcome in (("original", "completed"), ("wrong-body", "safetyViolation"), ("rebound", "completed")):
        yield ("LibraryDeclarationTests/configuredCheckedCallUsesLinkedBody",
               f"Semantic probe · linked-{link} · TLC={outcome}")
    for budget in (1, 2, 3):
        yield ("ExplorationControlTLCTests/tlcFindsTheStatesOurCheckerFinds",
               f"Semantic probe · exploration-budget-{budget} · TLC=completed")

    for profile, outcome in (("strict", "completed"), ("relaxed", "livenessViolation")):
        yield ("PlusCalFairnessSelectionTLCTests/checksSelectedFairnessAfterTranslation",
               f"Semantic probe · pluscal-{profile} · TLC={outcome}")
    yield ("ShortestTraceSearchReachabilityTraceTests/reversedAdjacencySelectsTheOtherShortestRoute",
           "Semantic probe · shortest-tie · states=0,2,3")


def check(log):
    expected = Counter(receipt for _, receipt in cases())
    if any(count != 1 for count in expected.values()):
        print("Duplicate receipt declared in the semantic probe registry.")
        return False

    lines = log.splitlines()
    actual = Counter(line for line in lines if line.startswith(("Camera discard check · ", "Semantic probe · ")))
    print("### Required semantic probes")
    print(f"\n{sum((actual & expected).values())}/{sum(expected.values())} required observations.")
    print("Full upstream comparisons and release admission are separate.\n")
    for receipt in expected:
        print(f"- {'PASS' if actual[receipt] == 1 else 'FAIL'} {receipt} (observed {actual[receipt]})")
    for receipt in actual - expected:
        print(f"- Unexpected or repeated observation — {receipt}")
    completion = re.compile(r"(?:✔ )?Test run with [1-9][0-9]* tests?(?: in [1-9][0-9]* suites?)? "
                            r"passed after [0-9]+(?:[.,][0-9]+)? seconds?\.")
    completed = [line for line in lines if completion.fullmatch(line)]
    if len(completed) != 1 or re.search(r"\bskipped\b", log, re.IGNORECASE):
        print("\nMissing clean Swift Testing completion or a required test skipped.")
        return False
    print(f"\n{completed[0]}")
    return expected == actual


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--filter", action="store_true")
    mode.add_argument("--log", type=Path)
    args = parser.parse_args()
    if args.filter:
        print("|".join(dict.fromkeys(test for test, _ in cases())))
    else:
        sys.exit(0 if check(args.log.read_text()) else 1)
