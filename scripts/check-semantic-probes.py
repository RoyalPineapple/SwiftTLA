#!/usr/bin/env python3
"""List the mandatory ordinary-CI reference probes and verify their actual receipts."""

import argparse
from collections import Counter
from itertools import chain, product
import json
from pathlib import Path
import re
import sys


def cases():
    for method, engines in (("admissionPolicy", ("admission-view", "admission-boundary")),
                            ("globalFreezePolicy", ("freeze-rejected", "freeze-first-hit")),
                            ("replayOccurrences", ("replay-occurrences",))):
        for engine in engines:
            yield (f"AdmissionAndReplayTLCTests/{method}", f"Semantic probe · {engine} · TLC=completed")
    for suite, method, engines in (("TemporalEnginePolicyTests", "checksPoliciesWithTLC", ("temporal-policy", "temporal-evidence")),
                                  ("LivenessOrchestrationTests", "checksSearchControlsWithTLC", ("loop-retry", "lasso-candidate-control"))):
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
                           ("strongFairnessReduction", "engine-strong-reduction"),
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
           "Semantic probe · field-identity-constant-guard · TLC=one commit, one disabled guard")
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
           "Semantic probe · linked-copy-findings · TLC=refusal detected; the gate refuses the overfilling send")
    yield ("CheckedOutputTLCTests/reinsertingALiveIDKeepsItsQueues",
           "Semantic probe · linked-copy-lifetime · TLC=reinsertion preserves the graph, replacement clears both queues")
    yield ("CheckedOutputTLCTests/roomForTwoAtOneAddress",
           "Semantic probe · linked-copy-capacity · TLC=19 states and 51 labeled edges with room for two")
    yield ("CheckedOutputTLCTests/processCopies",
           "Semantic probe · process-copies · TLC=18 owned states, 50 linked states, exact labeled edges for 2 ids")
    yield ("CheckedOutputTLCTests/singletonCompetesWithHire",
           "Semantic probe · mixed-process-copies · TLC=owned singleton and both hires are offered at startup")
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
    yield ("DiscoveryLevelTests/checksArrivalLevels",
           "Semantic probe · handwritten-level-read · traversal-dependent")
    for capacity, outcome in ((1, "exhausted · holds"), (2, "exhausted · holds"), (3, "three pushes · violated")):
        yield ("WireCapacityTests/firstViolationAtCapacityThree",
               f"Semantic probe · wire-capacity-{capacity} · {outcome}")


# Probes outside the SwiftTLATests product. Swift Testing prints one summary per test product.
GATE_SUITES = {"CheckedOutputTLCTests", "CompositionShapeTLCTests", "LinkedCopiesTLCTests"}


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


def supplemental_receipts():
    """The 22 historical supplemental outcomes plus the retained-claim and inside-run controls."""
    yield "Semantic probe · holder-sent-array · TLC=nine states, exact labeled edges"
    yield "Semantic probe · nested-link-interleaves · TLC=14 states, the ring taken before the clerk asks"
    yield "Semantic probe · own-write-before-refusing-member · TLC=three states, exact labeled edges"
    yield "Semantic probe · refused-press-changes-nothing · TLC=three states, exact labeled edges"
    yield "Semantic probe · stuck-mailbox · TLC=NoStuckMailbox violated where a ring and an answer wait on each other"
    yield "Semantic probe · tail-break · states=3 edges=3"
    for case in (
        "claim-confirmation", "claim-order", "engine-linked-partition", "live-claims", "retained-claims",
        "whole-checker",
    ):
        yield f"Semantic probe · {case} · TLC=completed"
    for variant in ("admitted", "rejectedAction", "coincidentInvariant"):
        yield f"Semantic probe · evaluation-admission-{variant} · TLC=evaluation invariant at x=3"
    for variant in ("beyondBoundary", "shortCircuit"):
        yield f"Semantic probe · evaluation-admission-{variant} · TLC=completed"
    for problem in (1, 2, 3, 4, 9, 22):
        yield f"Semantic probe · temporal-judge-{problem} · TLC=completed"
    for case in (
        "both-omitted", "cycle", "earliest", "empty", "idle", "input", "later-cycle", "parallel",
        "parallel-first", "self", "separate-roots", "guard-with-escape", "cycle-with-escape",
    ):
        yield f"Semantic probe · inside-run-{case} · TLC=completed"


def check_supplemental_receipts(log):
    """Compare the two product logs together. The serial Checker batches are reconciled separately."""
    expected = Counter(supplemental_receipts())
    actual = Counter(line for line in log.splitlines() if line.startswith(("Camera discard check · ", "Semantic probe · ")))
    if actual != expected:
        raise ValueError(f"Supplemental probes: missing {list((expected - actual).elements())}, "
                         f"unexpected or repeated {list((actual - expected).elements())}")
    print(f"- {len(expected)}/{len(expected)} supplemental observations received once.")


def checker_batches(lines, owner):
    """Check each ordered INSTANCE substitution, not just the two grand totals."""
    expected = {}
    for size in (1, 2):
        masks = range(1 << size)
        for edges in range(1 << (size * size)):
            for start in range(0, len(masks), 2):
                inputs = product([size], [edges], [start, start + 1], masks, masks, [0, 1], range(1, size + 1), [0])
                expected[f"checker-{size}-{edges}-{start}"] = ",".join(".".join(map(str, row)) for row in inputs)
    observed = {}
    for line in lines:
        if not line.startswith("Checker batch "):
            continue
        _, _, source, batch, states, rows = line.split()
        if source != owner or expected.pop(batch, None) != rows or int(states) <= 0:
            raise ValueError(f"Unexpected, repeated or malformed {source} Checker batch {batch}")
        observed[batch] = int(states)
    if expected:
        raise ValueError(f"Missing {owner} Checker batches {sorted(expected)}")
    return observed


def liveness_rows(lines):
    expected = set(range(16))
    observations = {}
    for line in lines:
        if not line.startswith("Liveness rows "):
            continue
        _, _, part, rows = line.split()
        partition = int(part)
        if partition not in expected:
            raise ValueError(f"Unexpected or repeated liveness partition {partition}")
        expected.remove(partition)
        entries = rows.split(",")
        if len(entries) != 256:
            raise ValueError(f"Incomplete liveness partition {partition}")
        for offset, row in enumerate(entries):
            case, states, missed = map(int, row.split(":"))
            if case != 256 * partition + offset or states < 1 or missed not in (0, 1):
                raise ValueError(f"Invalid liveness row {row} in partition {partition}")
            observations[case] = (states, missed)
    misses = sum(missed for _, missed in observations.values())
    if expected or not 0 < misses < 4096:
        raise ValueError(f"Missing liveness partitions {sorted(expected)} or invalid outcome count {misses}")
    print(f"Liveness · 4,096 inputs, {misses} where the goal can be missed, "
          f"{sum(states for states, _ in observations.values())} states")
    return observations


def check_ordinary(lines):
    if any(line.startswith(("Liveness rows ", "Checker batch ")) for line in lines):
        raise ValueError("Ordinary job repeated the temporal suite")


def formal_batches(formal):
    lines = formal.read_text().splitlines()
    if any(line.startswith("Liveness rows ") for line in lines):
        raise ValueError("TLC supplement repeated native liveness cases")
    return checker_batches(lines, "tlc")


def reconcile(native, formal=None):
    lines = native.read_text().splitlines()
    states = checker_batches(lines, "native")
    if formal is not None:
        observed = formal_batches(formal)
        for key in states:
            if observed[key] != states[key]:
                raise ValueError(f"{key} had {states[key]} native states and {observed[key]} TLC states")
    surface = "native and TLC" if formal is not None else "native"
    print(f"Checker · 34 batches, 4,128 inputs, {sum(states.values())} states ({surface})")


PRODUCTS = ("SwiftTLATests", "SwiftTLAGateTests")
SERIAL_TLC = {"SystemSchedulingModelTests/tlcChecksTheClaims", "CheckerSelfCheckTests/comparesSmallGraphs"}


def observed(path, *, native=False, multiple_products=False):
    """SwiftPM can append one complete Swift Testing run per test product."""
    finished, skipped = set(), set()
    with path.open() as stream:
        for first in stream:
            if (finished or skipped) and not multiple_products:
                raise ValueError(f"{path}: repeated Swift Testing run")
            ran, omitted = observed_run(path, chain((first,), stream), native)
            if (ran | omitted) & (finished | skipped):
                raise ValueError(f"{path}: repeated function across test products")
            finished.update(ran)
            skipped.update(omitted)
    if not finished and not skipped:
        raise ValueError(f"{path}: no Swift Testing run")
    return finished, skipped


def observed_run(path, stream, native):
    """Swift Testing v0. Use function IDs, never display labels or source file stems."""
    declared, started, ended, skipped = {}, Counter(), Counter(), Counter()
    begins, finishes, arguments = Counter(), Counter(), Counter()
    suites = set()
    known = set()
    opened = closed = 0
    for line in stream:
        record = json.loads(line)
        if record["version"] != 0:
            raise ValueError(f"{path}: unsupported Swift Testing event stream")
        item = record["payload"]
        kind = item["kind"]
        if record["kind"] == "test" and kind == "suite":
            suites.add(item["id"])
        elif record["kind"] == "test" and kind == "function":
            test = item["id"]
            if test in declared:
                raise ValueError(f"{path}: duplicate test {test}")
            declared[test] = item["isParameterized"]
            if item["isParameterized"]:
                arguments.update((test, case["id"]) for case in item.get("_testCases", ()))
        elif record["kind"] == "event":
            if kind == "runStarted":
                opened += 1
            elif kind == "runEnded":
                closed += 1
                completion = "passWithKnownIssue" if known else "pass"
                summary = [msg["text"] for msg in item["messages"] if msg["symbol"] == completion]
                if len(summary) != 1 or not re.match(rf"Test run with {len(declared)} tests? ", summary[0]):
                    raise ValueError(f"{path}: missing clean completion for {len(declared)} functions")
                break
            elif kind == "issueRecorded":
                # Native #check tests can intentionally receive and inspect a public issue.
                if not native or item["issue"].get("isKnown") is not True:
                    raise ValueError(f"{path}: unexpected issue")
                known.add(item["testID"])
            elif kind in ("testStarted", "testEnded", "testSkipped"):
                target = {"testStarted": started, "testEnded": ended, "testSkipped": skipped}[kind]
                target[item["testID"]] += 1
            elif kind in ("testCaseStarted", "testCaseEnded"):
                target = begins if kind == "testCaseStarted" else finishes
                target[item["testID"], item.get("_testCase", {}).get("id")] += 1
            elif kind in ("testCancelled", "testCaseCancelled"):
                raise ValueError(f"{path}: cancellation")
    if (opened, closed) != (1, 1) or not declared or started != ended or begins != finishes:
        raise ValueError(f"{path}: incomplete or repeated Swift Testing run")
    orphaned = (started.keys() | skipped.keys()) - suites - declared.keys()
    if known - (declared.keys() & started.keys()):
        raise ValueError(f"{path}: known issue outside an executed function")
    if orphaned:
        raise ValueError(f"{path}: results without declarations {sorted(orphaned)}")
    # Suite-level conditions also report their disabled methods, including all extensions.
    # Use the per-run IDs (including the discriminator) only within this invocation.
    required = Counter({key: count for key, count in arguments.items() if started[key[0]]})
    if required != finishes or any(count != 1 for count in finishes.values()):
        raise ValueError(f"{path}: missing, unexpected or repeated argument cases")
    ran_rows = {test for test, _ in finishes}
    for test, parameterized in declared.items():
        if started[test] + skipped[test] != 1 or (started[test] and parameterized and test not in ran_rows):
            raise ValueError(f"{path}: missing or repeated result for {test}")
    return declared.keys() & started.keys(), declared.keys() & skipped.keys()


def selector(test):
    # SwiftPM filters use Suite/method(labels:), without the event's source location.
    return test.split("(", 1)[0].split(".", 1)[1]


def benchmark(method):
    # The only non-TLC opt-ins in the two products.
    suite = method.split("/", 1)[0]
    return suite.endswith("BenchmarkTests") or method in {
        "ExternalFeatureCostTests/sample", "OneStepBodyTests/compiledActionGrowth"
    }


def exact_filter(methods):
    return r"(?:^|[./])(?:" + "|".join(map(re.escape, sorted(methods))) + r")\("


def mandatory_methods(directory):
    """Match actual Swift Testing completions to the selectors that own the receipts."""
    required = {name for name, _ in cases()}
    for product in PRODUCTS:
        finished, skipped = observed(directory / f"semantic-{product}.jsonl")
        expected = Counter(name for name in required
                           if (name.split("/")[0] in GATE_SUITES) == (product == "SwiftTLAGateTests"))
        actual = Counter(selector(test) for test in finished)
        if skipped or expected != actual or any(not test.startswith(product + ".") for test in finished):
            raise ValueError(f"{product}: missing {sorted(expected - actual)}, "
                             f"unexpected or repeated {sorted(actual - expected)}, skipped {sorted(skipped)}")
        print(f"- {product}: {len(actual)}/{len(expected)} mandatory methods completed.")


def supplement(ordinary, observed_in=None):
    """Use only paired ordinary artifacts after checking the required probe receipts."""
    mandatory = {name for name, _ in cases()}
    pending = {}
    discovered = Counter()
    for product in PRODUCTS:
        native, skipped = observed(ordinary / f"{product}.jsonl", native=True)
        for test in native | skipped:
            if not test.startswith(product + "."):
                raise ValueError(f"{product}: unexpected ID {test}")
            discovered[selector(test)] += 1
        pending[product] = {test for test in skipped if not benchmark(selector(test))}
    supplemental = {selector(test) for group in pending.values() for test in group}
    if mandatory & discovered.keys():
        raise ValueError("A mandatory probe was selected in the native run too")
    for method in SERIAL_TLC | supplemental:
        if discovered[method] != 1:
            raise ValueError(f"missing or ambiguous probe: {method}")
    serial = {test for test in pending[PRODUCTS[0]] if selector(test) in SERIAL_TLC}
    pending[PRODUCTS[0]] -= serial
    if {selector(test) for test in serial} != SERIAL_TLC or not all(pending.values()):
        raise ValueError("incomplete serial or empty supplemental product selection")
    if observed_in is None:
        return exact_filter(supplemental - SERIAL_TLC)
    pending["scheduling"] = serial
    for leg, expected in pending.items():
        finished, skipped = observed(observed_in / f"{leg}.jsonl")
        if skipped or expected != finished:
            raise ValueError(f"{leg}: missing {sorted(expected - finished)}, "
                             f"unexpected {sorted(finished - expected)}, skipped {sorted(skipped)}")
        print(f"- {leg}: {len(finished)}/{len(expected)} supplemental methods completed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--filter", action="store_true")
    mode.add_argument("--serial-tlc", action="store_true")
    mode.add_argument("--log", type=Path)
    mode.add_argument("--liveness", type=Path)
    mode.add_argument("--native", type=Path)
    mode.add_argument("--formal", type=Path)
    parser.add_argument("--temporal-log", type=Path, help="ordinary-temporal log for the paired TLC comparison")
    mode.add_argument("--supplement", type=Path, metavar="ORDINARY")
    parser.add_argument("--observed", type=Path, metavar="EVENTS")
    args = parser.parse_args()
    if args.observed and not (args.supplement or args.log):
        parser.error("--observed needs --supplement or --log")
    if args.filter:
        print(exact_filter({test for test, _ in cases()}))
    elif args.serial_tlc:
        print(exact_filter(SERIAL_TLC))
    elif args.liveness:
        liveness_rows(args.liveness.read_text().splitlines())
        reconcile(args.liveness)
    elif args.formal:
        batches = formal_batches(args.formal)
        print(f"Checker · 34 batches, 4,128 inputs, {sum(batches.values())} states (TLC)")
    elif args.native:
        check_ordinary(args.native.read_text().splitlines())
        directory = args.native.parent
        serial = directory / "ConcurrentNativeCheckTests.jsonl"
        ran, skipped = observed(serial)
        variants = [row["payload"]["_testCase"]["displayName"] for row in map(json.loads, serial.read_text().splitlines())
                    if row["payload"]["kind"] == "testCaseEnded"]
        if skipped or len(ran) != 1 or sorted(variants) != [".mainActor", ".ordinaryActor"]:
            sys.exit("Missing or repeated serial cancellation case")
    elif args.supplement:
        try:
            selection = supplement(args.supplement, args.observed)
            if args.observed:
                check_supplemental_receipts((args.observed / "swift-test.log").read_text())
                if not args.temporal_log:
                    parser.error("--supplement with --observed requires --temporal-log")
                reconcile(args.temporal_log, args.observed / "swift-test.log")
            if selection:
                print(selection)
        except (OSError, KeyError, ValueError, IndexError) as error:
            sys.exit(f"Invalid supplemental evidence: {error}")
    else:
        if not check(args.log.read_text()):
            sys.exit(1)
        if args.observed:
            mandatory_methods(args.observed)
