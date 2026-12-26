@testable import SwiftTLA
import Testing

struct GraphEngineClaimAuditTests {
    @Test("The shortest trace rejects a skipped earlier initial and a later equal-length predecessor")
    func traceRejectsWrongTie() throws {
        let config = ShortestTraceSearch.Configuration(stateCount: 3, offsets: [0, 1, 2, 2], targets: [3, 3],
            initial: [2, 1, 2], goal: 3)
        var machine = try ShortestTraceSearch.Machine.makeMachine(configuration: config)
        _ = try machine.runToCompletion(maximumSteps: config.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.state.trace == [2, 3])
        var roots = machine.state
        roots.queue = [1, 2, 3]
        let wrongRoots = try ShortestTraceSearch.Machine._machineForRefinement(
            roots, carrying: machine.snapshot._swiftTLACarried, configuration: config)
        #expect(try wrongRoots.violatedInvariants(checking: [.initialRootsKeepFirstOccurrence], atLevel: 1)
            == [.initialRootsKeepFirstOccurrence])
        var parent = machine.state
        parent.parent[2] = 1
        parent.parentEdge[2] = 1
        let wrongParent = try ShortestTraceSearch.Machine._machineForRefinement(
            parent, carrying: machine.snapshot._swiftTLACarried, configuration: config)
        #expect(try wrongParent.violatedInvariants(checking: [.parentsUseTheFirstOrderedEdge], atLevel: 1)
            == [.parentsUseTheFirstOrderedEdge])
    }

    @Test("The SCC model rejects a reversed completion order for disconnected singleton components")
    func componentsRejectReverseOrder() throws {
        let config = StronglyConnectedComponents.Configuration(successors: [[], []])
        var machine = try StronglyConnectedComponents.Machine.makeMachine(configuration: config)
        _ = try machine.runToCompletion(maximumSteps: config.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var reversed = machine.state
        reversed.component.swapAt(0, 1)
        let corrupted = try StronglyConnectedComponents.Machine._machineForRefinement(
            reversed, carrying: machine.snapshot._swiftTLACarried, configuration: config)
        #expect(try corrupted.violatedInvariants(checking: [.componentsFinishInDepthFirstOrder], atLevel: 1)
            == [.componentsFinishInDepthFirstOrder])
    }

    @Test("A numbered path cannot claim it took an action absent from that path")
    func cycleRejectsForgedStatus() throws {
        let config = FairCycleSearch.Configuration(nodeCount: 1, offsets: [0, 1], targets: [1], ranks: [1],
            conditionCount: 1, strong: [true], takes: [false], enabled: [true], required: [false], root: 1)
        var machine = try FairCycleSearch.Machine.makeMachine(configuration: config)
        _ = try machine.runToCompletion(maximumSteps: config.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(!machine.state.found)
        var forged = machine.state
        forged.status[0] = 2
        let corrupted = try FairCycleSearch.Machine._machineForRefinement(
            forged, carrying: machine.snapshot._swiftTLACarried, configuration: config)
        #expect(try corrupted.violatedInvariants(checking: [.configurationsDescribeTheirWalks], atLevel: 1)
            == [.configurationsDescribeTheirWalks])
        #expect(try corrupted.violatedInvariants(checking: [.completionsMatchFairnessDefinition], atLevel: 1)
            == [.completionsMatchFairnessDefinition])
    }

    @Test("A confirmed nonstuttering transition needs a positive probe and a rejection cannot be discarded")
    func refinementRejectsFalseEvidence() throws {
        let config = RefinementSearch.Configuration(initialAllowed: [true], offsets: [0, 1, 1], targets: [1],
            projections: [0, 1], fairnessCount: 0, scope: .full, fairnessUnavailable: false)
        var machine = try RefinementSearch.Machine.makeMachine(configuration: config)
        try machine.step(.scanInitial)
        try machine.step(.scanInitial)
        try machine.step(.scanEdge)
        var failing = machine
        try machine.step(.answerTransition(allowed: true))
        var missing = machine.state
        missing.approvedProbes = 0
        let skipped = RefinementSearch.Machine._machineForRefinement(missing, configuration: config)
        #expect(try skipped.violatedInvariants(checking: [.everyNonstutterWasProbed], atLevel: 1)
            == [.everyNonstutterWasProbed])
        try failing.step(.answerTransition(allowed: false))
        var ignored = failing.state
        ignored.verdict = .satisfied
        let corrupted = RefinementSearch.Machine._machineForRefinement(ignored, configuration: config)
        #expect(try corrupted.violatedInvariants(checking: [.failedObservationsAreDecisive], atLevel: 1)
            == [.failedObservationsAreDecisive])
    }

    @Test("A successful first prefix must still have a continuation before emitting a required-prefix candidate")
    func candidateRejectsSkippedContinuation() throws {
        let config = LassoCandidateControl.Configuration(componentSizes: [1], stateCount: 2, initialCount: 1,
            requiresPrefix: true, requiredPrefixCount: 1)
        var machine = try LassoCandidateControl.Machine.makeMachine(configuration: config)
        try machine.step(.advanceRoot)
        try machine.step(.answerCycle(found: true))
        try machine.step(.answerPrefix(found: true))
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var skipped = machine.state
        skipped.phase = .advancePrefix
        let corrupted = LassoCandidateControl.Machine._machineForRefinement(skipped, configuration: config)
        #expect(try corrupted.violatedInvariants(checking: [.candidatesMatchSearchAnswers], atLevel: 1)
            == [.candidatesMatchSearchAnswers])
    }
}
