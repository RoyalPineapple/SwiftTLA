@testable import SwiftTLA
import Testing

/// The refinement engine asks for observations in the same order as the original checker, and its answer
/// is the first concrete failure, a missing-evidence result, or satisfaction after all checks.
struct RefinementSearchModelTests {
    private typealias Search = RefinementSearch

    private struct Observations {
        var configuration: Search.Configuration
        var edgesAllowed: [Bool]
        var conditionsHold: [Bool]
        var fairBehavior: Bool
    }

    private struct Decision: Equatable {
        let verdict: Search.Verdict
        var initial: Int? = nil
        var edge: Int? = nil
        var condition: Int? = nil
    }

    /// Original traversal order and verdict precedence, independently evaluated from the supplied observations.
    private func witness(_ observations: Observations) -> Decision {
        let config = observations.configuration
        if let index = config.initialAllowed.firstIndex(of: false) {
            return Decision(verdict: .initialFailure, initial: index)
        }
        for source in config.projections.indices {
            for edge in config.offsets[source]..<config.offsets[source + 1] {
                if config.projections[source] != config.projections[config.targets[edge]] && !observations.edgesAllowed[edge] {
                    return Decision(verdict: .transitionFailure, edge: edge)
                }
            }
        }
        if config.scope == .traversal { return Decision(verdict: .traversalContext) }
        if config.fairnessCount > 0 {
            if config.fairnessUnavailable { return Decision(verdict: .fairnessUnavailable) }
            if let condition = observations.conditionsHold.firstIndex(of: false) {
                return Decision(verdict: .fairnessFailure, condition: condition)
            }
        }
        if config.scope == .view { return Decision(verdict: .viewOmitted) }
        if config.scope == .fingerprint { return Decision(verdict: .fingerprintOmitted) }
        if config.fairnessCount > 0 && !observations.fairBehavior { return Decision(verdict: .noFairBehavior) }
        return Decision(verdict: .satisfied)
    }

    private func run(_ observations: Observations) throws -> Decision {
        var machine = try Search.Machine.makeMachine(configuration: observations.configuration)
        while machine.state.phase != .done {
            let state = machine.state
            switch state.phase {
            case .initials: try machine.step(.scanInitial)
            case .edges: try machine.step(.scanEdge)
            case .probing:
                #expect(observations.configuration.projections[state.source]
                    != observations.configuration.projections[observations.configuration.targets[state.edge]])
                try machine.step(.answerTransition(allowed: observations.edgesAllowed[state.edge]))
            case .fairness: try machine.step(.answerFairness(holds: observations.conditionsHold[state.condition]))
            case .fairBehavior: try machine.step(.answerFairBehavior(exists: observations.fairBehavior))
            case .done: break
            }
        }
        let state = machine.state
        return Decision(verdict: state.verdict, initial: state.verdict == .initialFailure ? state.initial : nil,
            edge: state.verdict == .transitionFailure ? state.edge : nil,
            condition: state.verdict == .fairnessFailure ? state.condition : nil)
    }

    @Test("The engine preserves first-failure and missing-evidence precedence on seeded generated graphs")
    func matchesTheOriginalTraversal() throws {
        var generator = SeededGenerator(state: 0x52E_F1)
        var seen: Set<Search.Verdict> = []
        for _ in 0..<4_000 {
            let count = Int.random(in: 1...4, using: &generator)
            let initial = (0..<Int.random(in: 1...count, using: &generator)).map { _ in
                Int.random(in: 0...5, using: &generator) != 0
            }
            let edges = (0..<count).map { _ in
                (0..<Int.random(in: 0...3, using: &generator)).map { _ in Int.random(in: 0..<count, using: &generator) }
            }
            let targets = Array(edges.joined())
            let fairness = Int.random(in: 0...3, using: &generator)
            let observations = Observations(configuration: .init(initialAllowed: initial,
                offsets: edges.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) }, targets: targets,
                projections: (0..<count).map { _ in Int.random(in: 0..<count, using: &generator) },
                fairnessCount: fairness,
                scope: Search.Scope.allCases[Int.random(in: Search.Scope.allCases.indices, using: &generator)],
                fairnessUnavailable: Int.random(in: 0...4, using: &generator) == 0),
                edgesAllowed: targets.map { _ in Int.random(in: 0...3, using: &generator) != 0 },
                conditionsHold: (0..<fairness).map { _ in Int.random(in: 0...2, using: &generator) != 0 },
                fairBehavior: Bool.random(using: &generator))
            let decision = try run(observations)
            #expect(decision == witness(observations))
            seen.insert(decision.verdict)
        }
        #expect(seen == Set(Search.Verdict.allCases).subtracting([.pending]))
    }

    @Test("Every possible observation sequence maintains the invariants and terminates",
        arguments: Search.Scope.allCases, [false, true])
    func modelHoldsItsClaims(scope: RefinementSearch.Scope, unavailable: Bool) throws {
        let configuration = Search.Configuration(initialAllowed: [true, true], offsets: [0, 3, 5],
            targets: [0, 1, 1, 1, 0], projections: [0, 1], fairnessCount: 2,
            scope: scope, fairnessUnavailable: unavailable)
        let report = try Search.Machine.ValidationScenario.run("refinement", configuration: configuration,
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
        let report = try Search.Machine.ValidationScenario.run("invalid-initial", configuration: config,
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
