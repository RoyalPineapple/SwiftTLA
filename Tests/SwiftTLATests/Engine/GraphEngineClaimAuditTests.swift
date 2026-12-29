@testable import SwiftTLA
@testable import struct SwiftTLAEngineModels.FairCycleSearchSelfCheck
import Testing

struct GraphEngineClaimAuditTests {
    @Test("The shortest trace rejects a skipped earlier initial and a later equal-length predecessor")
    func traceRejectsWrongTie() throws {
        let config = ShortestTraceSearch.Configuration(stateCount: 3, offsets: [0, 1, 2, 2], targets: [3, 3],
            initial: [2, 1, 2], goal: 3)
        var machine = try ShortestTraceSearch.makeMachine(configuration: config)
        _ = try machine.runToCompletion(maximumSteps: config.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(machine.trace == [2, 3])
        let wrongRoots = try machine.replacing(queue: [1, 2, 3])
        #expect(try wrongRoots.violatedInvariants(checking: [.initialRootsKeepFirstOccurrence], atLevel: 1)
            == [.initialRootsKeepFirstOccurrence])
        var parentParent = machine.parent
        parentParent[2] = 1
        var parentParentEdge = machine.parentEdge
        parentParentEdge[2] = 1
        let wrongParent = try machine.replacing(parent: parentParent, parentEdge: parentParentEdge)
        #expect(try wrongParent.violatedInvariants(checking: [.parentsUseTheFirstOrderedEdge], atLevel: 1)
            == [.parentsUseTheFirstOrderedEdge])
    }

    @Test("The SCC model rejects a reversed completion order for disconnected singleton components")
    func componentsRejectReverseOrder() throws {
        let config = StronglyConnectedComponents.Configuration(successors: [[], []])
        var machine = try StronglyConnectedComponents.makeMachine(configuration: config)
        _ = try machine.runToCompletion(maximumSteps: config.stepBound)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var reversedComponent = machine.component
        reversedComponent.swapAt(0, 1)
        let corrupted = try machine.replacing(component: reversedComponent)
        #expect(try corrupted.violatedInvariants(checking: [.componentsFinishInDepthFirstOrder], atLevel: 1)
            == [.componentsFinishInDepthFirstOrder])
    }

    @Test("A numbered path cannot claim it took an action absent from that path")
    func cycleRejectsForgedStatus() throws {
        let config = FairCycleSearchSelfCheck.Configuration(offsets: [0, 1], targets: [1], ranks: [1],
            strong: [true], takes: [false], enabled: [true], required: [false], root: 1)
        let machine = try completedSearch(config)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(!machine.found)
        var forgedStatus = machine.status
        forgedStatus[0] = 2
        let corrupted = try machine.replacing(status: forgedStatus)
        #expect(try corrupted.violatedInvariants(checking: [.configurationsDescribeTheirWalks], atLevel: 1)
            == [.configurationsDescribeTheirWalks])
        #expect(try corrupted.violatedInvariants(checking: [.completionsMatchFairnessDefinition], atLevel: 1)
            == [.completionsMatchFairnessDefinition])
    }

    @Test("A confirmed nonstuttering transition needs a positive probe and a rejection cannot be discarded")
    func refinementRejectsFalseEvidence() throws {
        let config = ProjectionReview.Configuration(initialAllowed: [true], offsets: [0, 1, 1], targets: [2], redirects: [],
            projections: [0, 1], fairnessCount: 0, scope: .full, fairnessUnavailable: false)
        var machine = try ProjectionReview.makeMachine(configuration: config)
        try machine.step(.scanInitial)
        try machine.step(.scanInitial)
        try machine.step(.scanEdge)
        var failing = machine
        try machine.step(.answerTransition(allowed: true))
        let skipped = machine.replacing(approvedProbes: 0)
        #expect(try skipped.violatedInvariants(checking: [.everyNonstutterWasProbed], atLevel: 1)
            == [.everyNonstutterWasProbed])
        try failing.step(.answerTransition(allowed: false))
        let corrupted = failing.replacing(verdict: .satisfied)
        #expect(try corrupted.violatedInvariants(checking: [.failedObservationsAreDecisive], atLevel: 1)
            == [.failedObservationsAreDecisive])
    }

    @Test("The selected lasso must start at a root and close its loop with one edge per move")
    func rejectsBrokenContinuation() throws {
        typealias Search = SwiftTLA.LassoSearch
        let initial = try _CheckedSubject<Search>.makeMachine()._systemModel()
        // Vary the stored trace under the same root, without asking Init to accept a completed search.
        func candidate(_ best: SwiftTLA.Trace) -> Search {
            Search(cycles: initial.cycles, paths: initial.paths, phase: initial.phase,
                graph: initial.graph, fairness: initial.fairness, stateRanks: initial.stateRanks,
                actionRanks: initial.actionRanks, region: initial.region, groups: initial.groups,
                group: initial.group, roots: initial.roots, eligible: initial.eligible,
                layer: initial.layer, nearest: initial.nearest, required: initial.required,
                offsets: initial.offsets, targets: initial.targets, moves: initial.moves, takes: initial.takes,
                root: initial.root, starts: [1], start: initial.start, triggers: initial.triggers,
                trigger: initial.trigger, first: initial.first, loop: initial.loop, loopMoves: initial.loopMoves, best: best)
        }
        let valid = candidate(.init(path: [1, 2], loop: [2], edges: [1, 0]))
        #expect(valid.witnessCloses)
        let skipped = candidate(.init(path: [1], loop: [2], edges: [0]))
        #expect(!skipped.witnessCloses)
        let rootless = candidate(.init(path: [2], loop: [2], edges: [0]))
        #expect(!rootless.witnessCloses)
        let missing = candidate(.init(path: [1, 2], loop: [2], edges: [0]))
        #expect(!missing.witnessCloses)
    }
}

private extension ShortestTraceSearch {
    func replacing(parent parentValue: [Int]? = nil, parentEdge parentEdgeValue: [Int]? = nil,
        queue queueValue: [Int]? = nil) throws -> Self {
        let altered = Self(stateCount: stateCount, offsets: offsets, targets: targets, initial: initial,
            goal: goal, level: level, parent: parentValue ?? parent, parentEdge: parentEdgeValue ?? parentEdge,
            queue: queueValue ?? queue, admitted: admitted, head: head, current: current, edge: edge,
            candidate: candidate, found: found, walker: walker, trace: trace, traceEdges: traceEdges)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried, configuration: configuration)
    }
}

private extension StronglyConnectedComponents {
    func replacing(component componentValue: [Int]? = nil) throws -> Self {
        let altered = Self(count: count, offsets: offsets, targets: targets, index: index, lowlink: lowlink,
            component: componentValue ?? component, parent: parent, cursor: cursor, stack: stack, top: top,
            discovered: discovered, components: components, root: root, current: current, candidate: candidate)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried, configuration: configuration)
    }
}

private extension FairCycleSearch {
    func replacing(status statusValue: [Int]? = nil) throws -> Self {
        let altered = Self(searching: searching, graph: graph, ranks: ranks, fairness: fairness,
            required: required, root: root, node: node, visited: visited, status: statusValue ?? status,
            level: level, parent: parent, parentEdge: parentEdge, numbered: numbered, head: head,
            current: current, edge: edge, bestParent: bestParent, bestEdge: bestEdge, found: found,
            walker: walker, cycle: cycle, cycleEdges: cycleEdges)
        return try Self._machineForRefinement(altered, carrying: _swiftTLACarried)
    }
}

private extension ProjectionReview {
    func replacing(verdict verdictValue: Verdict? = nil, approvedProbes approvedProbesValue: Int? = nil) -> Self {
        Self(initialAllowed: initialAllowed, offsets: offsets, targets: targets, redirects: redirects,
            projections: projections, fairnessCount: fairnessCount, scope: scope,
            fairnessUnavailable: fairnessUnavailable, phase: phase, verdict: verdictValue ?? verdict,
            initial: initial, source: source, edge: edge, condition: condition, approvedEdges: approvedEdges,
            approvedConditions: approvedConditions, approvedProbes: approvedProbesValue ?? approvedProbes,
            rejectedEdge: rejectedEdge, rejectedCondition: rejectedCondition, behaviorAnswer: behaviorAnswer)
    }
}
