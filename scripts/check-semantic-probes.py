#!/usr/bin/env python3
"""List the mandatory ordinary-CI reference probes and verify their actual receipts."""

import argparse
from collections import Counter
from pathlib import Path
import re
import sys


def cases():
    for method, engines in (("admissionPolicy", ("admission-view", "admission-boundary")),
                            ("globalFreezePolicy", ("freeze-rejected", "freeze-first-hit")),
                            ("replayControl", ("replay-control",))):
        for engine in engines:
            yield (f"AdmissionAndReplayTLCTests/{method}", f"Semantic probe · {engine} · TLC=completed")
    for suite, method, engines in (("TemporalEnginePolicyTests", "checksPoliciesWithTLC", ("temporal-policy", "temporal-evidence")),
                                  ("LivenessOrchestrationTests", "checksSearchControlsWithTLC", ("component-pruning", "lasso-candidate-control"))):
        for engine in engines:
            yield (f"{suite}/{method}", f"Semantic probe · {engine} · TLC=completed")
    for suite, method, engines in (("LiveExecutionTLCTests", "checksCommitment", ("live-execution",)),
                                  ("OutcomeDispatchTLCTests", "checksPriority", ("outcome-dispatch",)),
                                  ("FiniteDomainOperationsTLCTests", "checksEnumerationAndSampling", ("finite-domain-product", "finite-domain-sample")),
                                  ("CandidateIndexTLCTests", "checksIndex", ("candidate-index",)),
                                  ("ChoiceEnumerationTLCTests", "checksCachedOrders", ("choice-enumeration-cache",))):
        for engine in engines:
            yield (f"{suite}/{method}", f"Semantic probe · {engine} · TLC=completed")
    yield ("NumericFoldTLCTests/checksCancellation", "Semantic probe · numeric-fold · TLC=completed")
    yield ("DictionaryKeyInsertionAndRemovalTLCTests/dictionarySubscriptUpdates",
           "Semantic probe · dictionary-subscript-updates · TLC=completed")
    yield ("HelperFunctionTLCTests/localArraySubscripts",
           "Semantic probe · helper-local-array-subscripts · TLC=completed")
    yield ("TotalMapReadingTests/tlcAgreesForPresentKeys",
           "Semantic probe · total-map-present-keys · TLC=completed")
    yield ("OrderedSelectionTLCTests/checksFirstMatch", "Semantic probe · ordered-selection · TLC=completed")
    yield ("SchedulerTLCTests/agreesWithTLC", "Semantic probe · scheduler · TLC=completed")
    for method, engine in (("checksDependencyOrder", "dependency-order"),
                           ("checksInitializationCertificate", "initialization-certificate"),
                           ("checksPostOrderClosure", "post-order-closure"),
                           ("checksValueNumbering", "value-numbering"),
                           ("checksVisibleSymbols", "visible-symbols")):
        yield (f"CompilerEngineTLCTests/{method}", f"Semantic probe · {engine} · TLC=completed")
    for method, engine in (("bipartiteMatching", "engine-bipartite-matching"),
                           ("fairComponentVerdict", "engine-fair-component-verdict"),
                           ("fairCycleSearch", "engine-fair-cycle-search"),
                           ("refinementSearch", "engine-refinement-search"),
                           ("shortestTraceSearch", "engine-shortest-trace-search"),
                           ("stronglyConnectedComponents", "engine-strongly-connected-components"),
                           ("systemScheduling", "engine-system-scheduling-fifo"),
                           ("witnessSelection", "engine-witness-selection")):
        yield (f"GraphEngineTLCTests/{method}", f"Semantic probe · {engine} · TLC=completed")
    for engine in ("check-verdict", "public-action-verdict", "exact-exploration-verdict"):
        yield ("CheckVerdictTLCTests/checksDecisions", f"Semantic probe · {engine} · TLC=completed")
    yield ("ExecutableFieldIdentityTests/configuredCollectionIdentity",
           "Semantic probe · field-identity-read-only-write · TLC=changing the preserved input violates the authored frame")
    yield ("TypedProcessTransitionTests/configuredCustomerTurns",
           "Semantic probe · typed-customer-turn · TLC=two starts, two advancing turns, terminal self-loop and ordered overflow")
    yield ("ExecutableFieldIdentityTests/configuredRejectingGuards",
           "Semantic probe · field-identity-constant-guard · TLC=one commit, one disabled guard, one reached overflow before rejection")
    for selection in ("available", "unselected"):
        yield ("ExecutableFieldIdentityTests/configuredPayloadEnabledness",
               f"Semantic probe · field-identity-payload-{selection} · TLC=three states with only the admitted payload edge and Finish")
    yield ("ExecutableFieldIdentityTests/configuredSignedNestedOperands",
           "Semantic probe · field-identity-signed-nested · TLC=two starts, six labeled outcomes, division by zero without a successor")
    yield ("ExecutableFieldIdentityTests/configuredWideNestedOperands",
           "Semantic probe · field-identity-wide-nested · TLC=two starts, two labeled outcomes, strict and lazy overflow without successors")
    yield ("ExecutableFieldIdentityTests/configuredRemovalAndAppend",
           "Semantic probe · field-identity-remove-append · TLC=two starts, four labeled outcomes, two failing actions without successors")
    for model in ("counter", "reordered", "flag-set"):
        yield ("ExecutableFieldIdentityTests/configuredCollectionIdentity",
               f"Semantic probe · field-identity-{model} · TLC=one start and one labeled insertion")
    for model, result in (
        ("twins", "two starts, two labeled copies and first overflow"),
        ("equal-wrong-writer", "equal values conceal the wrong writer"),
        ("distinct-wrong-writer", "safetyViolation"),
    ):
        yield ("ExecutableFieldIdentityTests/configuredTwinIdentity",
               f"Semantic probe · field-identity-{model} · TLC={result}")
    yield ("CompileAssumptionTests/configuredInsertion",
           "Semantic probe · insertion-assumption · three labeled commits and one disabled overflow action")
    yield ("CompileAssumptionTests/configuredInsertion",
           "Semantic probe · insertion-assumption-wrong-declaration · TLC=safetyViolation")
    yield ("ReachedChoiceTests/exportedChoiceBypassesAnEmptyDomainWhenThePrefixFails",
           "Semantic probe · reached-choice · starts=1 states=2 edges=1")
    for member in ("false", "true"):
        for prop in ("RightPulses", "AllFinish"):
            result = "completed" if member == "true" and prop == "RightPulses" else "livenessViolation"
            yield ("RetryFairnessTests/configuredTLC", f"Semantic probe · retry-family-{member}-{prop} · TLC={result}")
    for strong, result in ((0, "livenessViolation"), (1, "completed")):
        yield ("RetryFairnessTests/configuredTLC", f"Semantic probe · retry-toggle-{strong} · TLC={result}")
    for model, result in (("terminal", "completed"), ("cycle", "livenessViolation")):
        yield ("ViewWitnessReplayTests/configuredConcreteCycles", f"Semantic probe · view-lasso-{model} · TLC={result}")
    for method, original, mutant in (
        ("configuredHourClockWrapMutation", "hour-wrap-to-one", "hour-wrap-to-two"),
        ("configuredOmittedOverflowMutation", "retained-overflow", "dropped-overflow"),
        ("configuredWrongContinuationMutation", "authored-continuation", "wrong-continuation"),
    ):
        for case, result in ((original, "completed"), (mutant, "safetyViolation")):
            yield (f"BehavioralMutationTests/{method}", f"Semantic probe · {case} · TLC={result}")
    for probe, result in (
        ("ordered", "completed with five commits and an ordered failure"),
        ("equal-binder", "equal value; both physical reads reject the stale writer"),
        ("distinct-binder", "stale writer violates authored state"),
        ("initial-success", "one initialized state"),
        ("initial-overflow", "first failure, before bindings and no start"),
    ):
        method = "configuredInitialization" if probe.startswith("initial-") else "configuredAssignments"
        yield (f"AssignmentFamilyTests/{method}", f"Semantic probe · assignment-family-{probe} · TLC={result}")
    yield ("GraphMutationTests/waterJugMutationsPreserveAllOtherGraphFacts",
           "Semantic probe · jug-graph · mutations=rejected")
    for corrupt, result in (("false", "completed"), ("true", "safetyViolation")):
        yield ("TransitionEffectDeliveryTests/cameraRequestParity",
               f"Camera discard check · corrupt={corrupt} · TLC={result}")
    for probe, result in (("original-writer", "completed"), ("wrong-writer", "safetyViolation")):
        yield ("AuthoredReadIdentityTests/emittedActionAndReadSubstitutionAreDistinguishedByTLC",
               f"Semantic probe · {probe} · TLC={result}")
    for probe, result in (
        ("language-execution-boundary-graph", "eight states with exact range and key-read outcomes"),
        ("language-execution-boundary-missing-key", "generated evaluation invariant rejects the reached missing key"),
    ):
        yield ("LanguageExecutionBoundaryTLCTests/configuredRangesAndKeys", f"Semantic probe · {probe} · TLC={result}")
    for probe, result in (
        ("optional-lookup-continuations", "15 states with all labeled edges and no failing successor"),
        ("optional-lookup-failure", "generated evaluation invariant rejects the reached lookup"),
    ):
        yield ("PrimitiveChoiceProcessBindingTests/configuredOptionalLookup", f"Semantic probe · {probe} · TLC={result}")
    yield ("CompositionShapeTLCTests/tlcGraphsAreTheHeldGraphs",
           "Semantic probe · composition-shapes · TLC=195 of 195 shapes accepted, each graph the held graph")
    yield ("LinkedCopiesTLCTests/tlcGraphIsTheHeldGraph",
           "Semantic probe · linked-copies-reopen · TLC=the held graph of T_LC_Reopen")
    yield ("LinkedCopiesTLCTests/tlcGraphIsTheHeldGraph",
           "Semantic probe · linked-copies-uneven · TLC=the held graph of T_LC_Uneven")
    yield ("ProcessTurnContractTests/formalTransferAfterPending",
           "Semantic probe · process-transfer-after-pending · TLC=completed")
    yield ("ContinuationFamilyTests/configuredContinuations",
           "Semantic probe · continuation-family · seed=0x1107c011 · TLC=all six exact labelled step relations")
    yield ("ContinuationFamilyMutationTests/wrongConfiguredContinuation",
           "Semantic probe · continuation-wrong-configured · seed=0x1107c011 · AuthoredContinuation rejects accept")
    for probe, result in (("exact-withdrawal", "completed"), ("short-withdrawal", "safetyViolation")):
        yield ("WithdrawalActionExpectationTests/configuredWithdrawal",
               f"Semantic probe · {probe} · TLC={result}")
    for probe in ("success", "overflow"):
        yield ("SupersededAssignmentTests/emittedSupersededAssignmentOutcome",
               f"Semantic probe · superseded-{probe} · TLC=completed")
    yield ("DictionaryKeyExtensionTests/exportedInsertReachesTwoDistinctFormalKeys",
           "Semantic probe · two-formal-keys · TLC=completed")
    yield ("FormalUnicodeKeyTransitionTests/oneUnicodeKeyInTLC",
           "Semantic probe · unicode-keys · TLC=completed")
    yield ("CheckedOutputTLCTests/ownedMembersStepTogether",
           "Semantic probe · owned-members-step-together · TLC=three states, exact labeled edges")
    yield ("CheckedOutputTLCTests/handlerRunsAfterTheCallReturns",
           "Semantic probe · owned-handler-after-return · TLC=three states, exact labeled edges")
    yield ("CheckedOutputTLCTests/requestAndAnswerEndInOneStep",
           "Semantic probe · owned-request-and-answer · TLC=three states, exact labeled edges")
    yield ("CheckedOutputTLCTests/linkedMessagesWaitInFlight",
           "Semantic probe · linked-messages-in-flight · TLC=eight states with exact labeled edges, ten with room for two, eight held")
    yield ("CheckedOutputTLCTests/copiesTakeEveryIdOfThePool",
           "Semantic probe · owned-copies-take-every-id · TLC=3, 9 and 27 states for 1, 2 and 3 ids, exact labeled edges for 2")
    yield ("CheckedOutputTLCTests/linkedCopies",
           "Semantic probe · linked-copies · TLC=81 states and 342 labeled edges for 2 ids")
    yield ("CheckedOutputTLCTests/linkedCopyFindings",
           "Semantic probe · linked-copy-findings · TLC=refusal and overfill detected")
    yield ("CheckedOutputTLCTests/reinsertingALiveIDKeepsItsQueues",
           "Semantic probe · linked-copy-lifetime · TLC=reinsertion preserves the graph, replacement clears both queues")
    yield ("CheckedOutputTLCTests/roomForTwoAtOneAddress",
           "Semantic probe · linked-copy-capacity · TLC=19 states and 51 labeled edges with room for two")
    yield ("CheckedOutputTLCTests/processCopies",
           "Semantic probe · process-copies · TLC=10 owned states, 50 linked states, exact labeled edges for 2 ids")
    yield ("CheckedOutputTLCTests/singletonRunsBeforeHire",
           "Semantic probe · mixed-process-copies · TLC=owned singleton runs before the first hire")
    yield ("CheckedOutputTLCTests/unfinishedCopiesCanDeadlock",
           "Semantic probe · stalled-process-copies · TLC=deadlock for blocked owned and linked workers")
    yield ("CheckedOutputTLCTests/refusedMessageIsAFinding",
           "Semantic probe · refused-linked-message · TLC=NoUnacceptedMessage violated where the chime refuses a ring")
    for probe, result in (("unicode-choice", "native=z · TLC=completed"),
                          ("unicode-choice-reversed", "TLC=safetyViolation")):
        yield ("UnicodeChoiceTests/choosesByOriginalByteOrder", f"Semantic probe · {probe} · {result}")
    for link, outcome in (("original", "completed"), ("wrong-body", "safetyViolation"), ("rebound", "completed")):
        yield ("LibraryDeclarationTests/configuredCheckedCallUsesLinkedBody",
               f"Semantic probe · linked-{link} · TLC={outcome}")
    for budget in (1, 2, 3):
        yield ("ExplorationControlTLCTests/tlcFindsTheStatesOurCheckerFinds",
               f"Semantic probe · exploration-control-{budget} · TLC=completed")
    for depth in (1, 2):
        yield ("SimulationControlTLCTests/tlcFindsTheStatesOurCheckerFinds",
               f"Semantic probe · simulation-control-{depth} · TLC=completed")

    yield ("ShortestTraceSearchReachabilityTraceTests/reversedAdjacencySelectsTheOtherShortestRoute",
           "Semantic probe · shortest-tie · states=0,2,3")
    for selection, outcome in (("negative", "safetyViolation"), ("eventual", "completed"),
                               ("combined", "safetyViolation")):
        yield ("ConstrainedFairnessTLCTests/selectedPropertiesKeepTheirClassification",
               f"Semantic probe · constrained-{selection} · TLC={outcome}")
    yield ("ConstraintBoundaryEvaluationTests/configuredTLCBoundaryFailure",
           "Semantic probe · evaluation-constraint-boundary · TLC=evaluation invariant at x=3")
    yield ("TemporalSafetyBoundaryTests/reportsConcreteExcludedArrival",
           "Semantic probe · temporal-safety-boundary · native=violated at x=3")
    for shape in ("BoundedState", "BoundedStep"):
        yield ("TemporalSafetyBoundaryTests/configuredTLCBoundarySafety",
               f"Semantic probe · temporal-safety-boundary · TLC={shape} violated at x=3")
    yield ("ConstrainedFairnessTests/doesNotCreditEmptyFairPopulation",
           "Semantic probe · constrained-fairness · temporal=vacuous")
    yield ("ViewRefinementTests/directQueryRejectsOmittedBehavior",
           "Semantic probe · view-omission · refinement=unavailable")
    yield ("ViewRefinementTests/redirectedEdgeLeavesRefinementUndetermined",
           "Semantic probe · refinement-redirect · full=violated · reduced=unavailable")
    for result in ('accepted model values', 'rejected {1, 2}', 'rejected {"a", "b"}', 'rejected {FALSE, TRUE}'):
        yield ("SymmetryTLCAdmissionTests/checksModelValueRequirement", f"Semantic probe · explicit-symmetry-kind · TLC={result}")
    yield ("AuthoredIntegerArithmeticTests/nativeSignedMatrix",
           "Semantic probe · signed-arithmetic · six signed starts agree with plain Swift and the generated graph exhausts twelve states")
    yield ("AuthoredIntegerArithmeticTests/configuredSignedMatrix",
           "Semantic probe · signed-arithmetic-tlc · pinned TLC exhausts twelve states with the independent signed result invariant")
    yield ("CheckingContextTests/threadsRunContext",
           "Semantic probe · handwritten-register-mutation · traversal-dependent")
    for capacity, outcome in ((1, "exhausted · holds"), (2, "exhausted · holds"), (3, "three pushes · violated")):
        yield ("WireCapacityTests/firstViolationAtCapacityThree",
               f"Semantic probe · wire-capacity-{capacity} · {outcome}")


# Probes outside the SwiftTLATests product. Swift Testing prints one summary per test product.
GATE_SUITES = {"CheckedOutputTLCTests"}


def products():
    return 1 + any(probe.split("/")[0] in GATE_SUITES for probe, _ in cases())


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
    # Swift Testing emits a plain check mark in CI and an Xcode private-use
    # glyph under the local toolchain. Count failed summaries as completions too.
    prefix = r"(?:✔ |[\U0010105B\U00100884]  )?"
    summary = re.compile(prefix + r"Test run with [0-9]+ tests? .+")
    passed = re.compile(prefix + r"Test run with [1-9][0-9]* tests? "
                        r"(?:in [1-9][0-9]* suites? )?passed after [0-9]+(?:[.,][0-9]+)? seconds?\.")
    completed = [line for line in lines if summary.fullmatch(line)]
    # A test name can describe skipped evaluation. Ignore only the quoted
    # name on start/pass events, never a skip result or its reason.
    event_name = re.compile(r'^\S*\s*Test "[^"]+" (?=started\.|passed after )')
    if (len(completed) != products() or not all(passed.fullmatch(line) for line in completed)
            or any(re.search(r"\bskipped\b", event_name.sub("", line), re.IGNORECASE) for line in lines)):
        print("\nMissing clean Swift Testing completion or a required test skipped.")
        return False
    print("\n" + "\n".join(completed))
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
