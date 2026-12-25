@_spi(Checking) @testable import SwiftTLA
import Testing

struct RefinementSearchModelTests {
    private typealias Search = RefinementSearch

    @Test("Stuttering edges need no probe and a concrete failure precedes missing fairness evidence")
    func firstFailingProbe() throws {
        let config = Search.Configuration(initialAllowed: [true], offsets: [0, 3, 3],
            targets: [0, 1, 1], projections: [0, 1], fairnessCount: 1, scope: .view, fairnessUnavailable: true)
        var machine = try Search.Machine.makeMachine(configuration: config)
        try machine.step(.scanInitial)
        try machine.step(.scanInitial)
        try machine.step(.scanEdge)
        #expect(machine.state.approvedEdges == 1 && machine.state.approvedProbes == 0)
        try machine.step(.scanEdge)
        #expect(machine.state.phase == .probing && machine.state.edge == 1)
        try machine.step(.answerTransition(allowed: false))
        #expect(machine.state.verdict == .transitionFailure)
        #expect(machine.state.rejectedEdge == 1)
        #expect(machine.state.phase == .done)
    }

    @Test("Every possible observation sequence maintains the invariants and terminates",
        arguments: Search.Scope.allCases, [false, true])
    func modelHoldsItsClaims(scope: RefinementSearch.Scope, unavailable: Bool) throws {
        let configuration = Search.Configuration(initialAllowed: [true, true], offsets: [0, 3, 5],
            targets: [0, 1, 1, 1, 0], projections: [0, 1], fairnessCount: 2,
            scope: scope, fairnessUnavailable: unavailable)
        let report = try CheckRequest<Search.Machine>("refinement", configuration: configuration,
            checking: Set(Search.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exhaustion failed: \(report)")
            return
        }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        let verdicts = Set(graph.transitions.keys.map(\.state.verdict))
        #expect(verdicts.contains(.transitionFailure))
        #expect(verdicts.contains(.pending))
        if scope == .traversal {
            #expect(verdicts == [.pending, .transitionFailure, .traversalContext])
        } else if unavailable {
            #expect(verdicts == [.pending, .transitionFailure, .fairnessUnavailable])
        } else {
            #expect(verdicts.contains(.fairnessFailure))
            #expect(verdicts.contains(.satisfied) == (scope == .full))
            #expect(verdicts.contains(.noFairBehavior) == (scope == .full))
        }
    }

    @Test("An invalid initial state cannot reach any concrete transition or fairness request")
    func rejectsInitialBeforeAnyOtherObservation() throws {
        let config = Search.Configuration(initialAllowed: [true, false, false], offsets: [0, 1], targets: [0],
            projections: [0], fairnessCount: 2, scope: .traversal, fairnessUnavailable: true)
        let report = try CheckRequest<Search.Machine>("invalid-initial", configuration: config,
            checking: Set(Search.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exhaustion failed: \(report)")
            return
        }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        let finished = graph.transitions.keys.map(\.state).filter { $0.phase == .done }
        #expect(finished.count == 1)
        #expect(finished.first?.verdict == .initialFailure)
        #expect(finished.first?.initial == 1)
        #expect(finished.first?.edge == 0)
        #expect(finished.first?.condition == 0)
    }

    @Test("Traversal-dependent results take precedence over omitted views, which take precedence over fingerprints")
    func reportsFirstScopeLimitation() {
        for traversal in [false, true] {
            for view in [false, true] {
                for fingerprint in [false, true] {
                    let omissions: [(Bool, Search.Scope)] = [(traversal, .traversal), (view, .view),
                        (fingerprint, .fingerprint)]
                    let first = omissions.first(where: { $0.0 })?.1 ?? .full
                    #expect(Search.scopeLimit(traversal: traversal, view: view, fingerprint: fingerprint) == first)
                }
            }
        }
    }

    @Test("The claims reject a skipped edge and an unproved success")
    func detectsFalseProgress() throws {
        let config = Search.Configuration(initialAllowed: [true], offsets: [0, 1], targets: [0],
            projections: [0], fairnessCount: 0, scope: .full, fairnessUnavailable: false)
        var machine = try Search.Machine.makeMachine(configuration: config)
        let actions: [Search.Action] = [.scanInitial, .scanInitial, .scanEdge, .scanEdge, .scanEdge]
        for action in actions {
            try machine.step(action)
        }
        #expect(machine.state.verdict == .satisfied)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        var skipped = machine.state
        skipped.approvedEdges = 0
        let noApproval = Search.Machine._machineForRefinement(skipped, configuration: config)
        #expect(try noApproval.violatedInvariants(checking: [.everyPreviousEdgeWasApproved], atLevel: 1)
            == [.everyPreviousEdgeWasApproved])
        var premature = machine.state
        premature.initial = 0
        let noInitialApproval = Search.Machine._machineForRefinement(premature, configuration: config)
        #expect(try noInitialApproval.violatedInvariants(checking: [.satisfiedExhaustsEveryCheck], atLevel: 1)
            == [.satisfiedExhaustsEveryCheck])
    }
}
