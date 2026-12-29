@_spi(Checking) @testable import SwiftTLA
import Testing

struct ProjectionReviewModelTests {
    private typealias Search = ProjectionReview

    @Test("Stuttering edges need no probe and a concrete failure precedes missing fairness evidence")
    func firstFailingProbe() throws {
        let config = Search.Configuration(initialAllowed: [true], offsets: [0, 3, 3],
            targets: [1, 2, 2], redirects: [], projections: [0, 1], fairnessCount: 1, scope: .view, fairnessUnavailable: true)
        var machine = try _CheckedSubject<Search>.makeMachine(configuration: config)
        try machine.step(.scanInitial)
        try machine.step(.scanInitial)
        try machine.step(.scanEdge)
        #expect(machine.approvedEdges == 1 && machine.approvedProbes == 0)
        try machine.step(.scanEdge)
        #expect(machine.phase == .probing && machine.edge == 1)
        try machine.step(.answerTransition(allowed: false))
        #expect(machine.verdict == .transitionFailure)
        #expect(machine.rejectedEdge == 1)
        #expect(machine.phase == .done)
    }

    @Test("Every possible observation sequence maintains the invariants and terminates",
        arguments: ProjectionScope.allCases, [false, true])
    func modelHoldsItsClaims(scope: ProjectionScope, unavailable: Bool) throws {
        let configuration = Search.Configuration(initialAllowed: [true, true], offsets: [0, 3, 5],
            targets: [1, 2, 2, 2, 1], redirects: [], projections: [0, 1], fairnessCount: 2,
            scope: scope, fairnessUnavailable: unavailable)
        let report = try CheckRequest<_CheckedSubject<Search>>("refinement", configuration: configuration,
            checking: Set(_CheckedSubject<Search>.Property.allCases), deadlock: nil).checkReport(maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exhaustion failed: \(report)")
            return
        }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        let verdicts = Set(graph.transitions.keys.map(\.verdict))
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
        let config = Search.Configuration(initialAllowed: [true, false, false], offsets: [0, 1], targets: [1], redirects: [],
            projections: [0], fairnessCount: 2, scope: .traversal, fairnessUnavailable: true)
        let report = try CheckRequest<_CheckedSubject<Search>>("invalid-initial", configuration: config,
            checking: Set(_CheckedSubject<Search>.Property.allCases), deadlock: nil).checkReport(maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exhaustion failed: \(report)")
            return
        }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        let finished = graph.transitions.keys.filter { $0.phase == .done }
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
                    let omissions: [(Bool, ProjectionScope)] = [(traversal, .traversal), (view, .view),
                        (fingerprint, .fingerprint)]
                    let first = omissions.first(where: { $0.0 })?.1 ?? .full
                    #expect(Search.scopeLimit(traversal: traversal, view: view, fingerprint: fingerprint) == first)
                }
            }
        }
    }

    @Test("The claims reject a skipped edge and an unproved success")
    func detectsFalseProgress() throws {
        let config = Search.Configuration(initialAllowed: [true], offsets: [0, 1], targets: [1], redirects: [],
            projections: [0], fairnessCount: 0, scope: .full, fairnessUnavailable: false)
        var machine = try _CheckedSubject<Search>.makeMachine(configuration: config)
        let actions: [Search.Action] = [.scanInitial, .scanInitial, .scanEdge, .scanEdge, .scanEdge]
        for action in actions {
            try machine.step(action)
        }
        #expect(machine.verdict == .satisfied)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        let noApproval = machine.replacing(approvedEdges: 0)
        #expect(try noApproval.violatedInvariants(checking: [.everyPreviousEdgeWasApproved], atLevel: 1)
            == [.everyPreviousEdgeWasApproved])
        let noInitialApproval = machine.replacing(initial: 0)
        #expect(try noInitialApproval.violatedInvariants(checking: [.satisfiedExhaustsEveryCheck], atLevel: 1)
            == [.satisfiedExhaustsEveryCheck])
    }

    @Test("An omitted move excludes full scope, and every redirect must name a physical position")
    func rejectedCoverage() throws {
        let malformed: [(ProjectionScope, Set<Int>)] = [(.full, [0]), (.view, [-1]), (.view, [1]), (.fingerprint, [0, 1])]
        for (scope, redirects) in malformed {
            let config = Search.Configuration(initialAllowed: [true], offsets: [0, 1, 1], targets: [2],
                redirects: redirects, projections: [0, 1], fairnessCount: 0, scope: scope, fairnessUnavailable: false)
            let invalid = try _CheckedSubject<Search>.makeMachine(configuration: config)
            #expect(try !invalid.assumptionsHold())
            let request = CheckRequest<_CheckedSubject<Search>>("invalidProjection", configuration: config,
                checking: Set(_CheckedSubject<Search>.Property.allCases), deadlock: nil)
            #expect(throws: ExplorationError.assumptionViolated) { try request.checkReport(maximumStates: 32) }
        }
    }

    @Test("A redirect never proves a transition, even if its representative changes the abstract state")
    func omittedMoveCannotProveRefinement() throws {
        let config = Search.Configuration(initialAllowed: [true], offsets: [0, 1, 1], targets: [2],
            redirects: [0], projections: [0, 1], fairnessCount: 0, scope: .view, fairnessUnavailable: false)
        var machine = try _CheckedSubject<Search>.makeMachine(configuration: config)
        #expect(try machine.assumptionsHold())
        try machine.step(.scanInitial)
        try machine.step(.scanInitial)
        for _ in 0..<4 { try machine.step(.scanEdge) }
        #expect(machine.verdict == .viewOmitted)
        #expect(machine.approvedProbes == 0)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        // All cursors are exhausted, so omission alone must invalidate a forged full proof.
        let full = Search.Configuration(initialAllowed: [true], offsets: [0, 1, 1], targets: [2],
        redirects: [0], projections: [0, 1], fairnessCount: 0, scope: .full, fairnessUnavailable: false)
        let falsePass = machine.replacing(settings: full, verdict: .satisfied)
        #expect(try falsePass.violatedInvariants(checking: [.satisfiedExhaustsEveryCheck], atLevel: 1)
            == [.satisfiedExhaustsEveryCheck])
    }

    @Test("An omitted symmetric start limits a later mapping beyond the selected claims")
    func lateMappingNeedsEveryRepresentative() throws {
        let machine = try _CheckedSubject<Search>.makeMachine(configuration: .init(
            initialAllowed: [true], offsets: [0, 0], targets: [], redirects: [], projections: [0],
            fairnessCount: 0, scope: .full, fairnessUnavailable: false))
        let checked = try CheckerRun.validate(initialMachines: [machine], maximumStates: 16,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false,
            stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
        let rows = try #require(checked.graph)
        for omitted in [false, true] {
            var identity = ValidationIdentityEvidence()
            identity.omittedInitial = omitted
            var graph = try ReachabilityGraph(machine: machine, starts: [machine], rows: rows,
                checking: .init(properties: [], checkDeadlock: false), behavior: .initialAndNext,
                fairness: [], firstFairVisit: nil, identityEvidence: identity, stateComparison: .exact, searchIdentity: .symmetry)
            func query() throws -> RefinementFailure<_CheckedSubject<Search>.Identity, _CheckedSubject<Search>.Action>? {
                try graph.refinementFailure(initialMachines: [machine], abstractBehavior: .initialAndNext) { _ in machine }
            }
            if omitted {
                #expect(throws: ExplorationError.refinementUnavailable(.viewOmittedSnapshots)) { try query() }
            } else {
                #expect(try query() == nil)
            }
        }
    }

    @Test("The owned review skips a redirect and requests the precise next eligible parallel slot")
    func mappedSlotSurvivesRedirect() throws {
        var run = _ModelRun(model: RetainedClaims(
            initialAllowed: [true], offsets: [0, 3, 3], targets: [2, 1, 2], redirects: [0],
            projections: [0, 1], fairnessCount: 0, scope: .view, fairnessUnavailable: false))
        var committed = 0
        var replies: [RetainedClaims.Output] = []
        func settle() throws {
            let accepted = try run.drive(guarded: false, committed: &committed, take: _checkingMove,
                publish: { model in
                    replies += model._said
                    model._said.removeAll()
                }, settle: { _, _ in })
            #expect(accepted)
        }
        try settle()
        #expect(replies == [.transition(source: 0, slot: 3)])
        #expect(throws: Refusal.self) { try run.model.answerCondition(holds: true) }
        try run.model.answerTransition(allowed: false)
        try settle()
        #expect(replies == [.transition(source: 0, slot: 3), .finished])
        #expect(run.model.review.verdict == .transitionFailure)
        #expect(run.model.review.rejectedEdge == 2)
        #expect(run.model.review.approvedProbes == 0)
    }
}

private extension ProjectionReview {
    func replacing(settings settingsValue: Configuration? = nil, verdict verdictValue: Verdict? = nil,
        initial initialValue: Int? = nil, approvedEdges approvedEdgesValue: Int? = nil) -> Self {
        Self(initialAllowed: settingsValue?.initialAllowed ?? initialAllowed,
            offsets: settingsValue?.offsets ?? offsets, targets: settingsValue?.targets ?? targets,
            redirects: settingsValue?.redirects ?? redirects,
            projections: settingsValue?.projections ?? projections,
            fairnessCount: settingsValue?.fairnessCount ?? fairnessCount, scope: settingsValue?.scope ?? scope,
            fairnessUnavailable: settingsValue?.fairnessUnavailable ?? fairnessUnavailable, phase: phase,
            verdict: verdictValue ?? verdict, initial: initialValue ?? initial, source: source, edge: edge,
            condition: condition, approvedEdges: approvedEdgesValue ?? approvedEdges,
            approvedConditions: approvedConditions, approvedProbes: approvedProbes, rejectedEdge: rejectedEdge,
            rejectedCondition: rejectedCondition, behaviorAnswer: behaviorAnswer)
    }
}
