@_spi(Checking) @testable import SwiftTLA
import Testing

struct StreamingCheckerTests {
    private func started(violations: Bool = false, goals: Bool = false, shorter: Bool = false,
                         graph: Bool = false) throws -> _CheckedSubject<Checker> {
        var checker = try _CheckedSubject<Checker>(configuredWith: .init(
            budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0, shorterStops: shorter,
            stopOnViolation: violations, stopOnReachability: goals, retainGraph: graph, temporalClaims: 0))
        let questions = try checker.send(.start)
        #expect(questions == [.initialStates])
        return checker
    }

    /// The initial state answers the constraint and claims before identity.
    private func initial(_ checker: inout _CheckedSubject<Checker>, goal: Bool = false, broken: Bool = false) throws
        -> [_CheckedSubject<Checker>.Output] {
        let boundary = try checker.send(.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true))
        #expect(boundary == [.checkConstraint])
        let claims = try checker.send(.constraint(holds: true))
        #expect(claims == [.reachability])
        let safety = try checker.send(.observedGoals(found: .init(members: [goal])))
        #expect(safety == [.invariants])
        return try checker.send(.safety(broken: .init(members: [broken])))
    }

    private func admitStart(_ checker: inout _CheckedSubject<Checker>) throws {
        let lookup = try initial(&checker)
        #expect(lookup == [.lookUpIdentity])
        let admission = try checker.send(.identity(seen: 0, moved: false))
        #expect(admission.count == 1)
        guard case .admitted = admission.first else { Issue.record("Expected an admission"); return }
    }

    @Test("The deterministic Checker and every synchronous descendant need no choice script")
    func deterministicReplyPath() {
        #expect(!Checker._inputCanChoose)
    }

    @Test("The graph-only turns omitted from streaming are idle until a search is requested")
    func graphTurnsWaitForAQuery() throws {
        let checker = try started()
        let model = try checker._systemModelForStep()
        let paths = model.paths._turnList.map { "paths_" + PathSearch._linkedName($0) }
        let judge = model.judge._turnList.map { "judge_" + TemporalJudge._linkedName($0) }
        #expect(!paths.isEmpty && !judge.isEmpty)
        #expect(model._turnList.map(Checker._linkedName) == paths + judge)
        #expect(model.paths.phase == .idle && model.judge.phase == .idle)
        for turn in model._turnList {
            var trial = model
            let taken = try trial._take(turn, includeStutters: true)
            #expect(!taken)
        }
    }

    @Test("A pending fair question refuses overlapping work and finite answers, then accepts exactly one observation")
    func pendingFairQuestion() throws {
        var run = CheckerRun.forGraph()
        let input = TemporalGraph(graph: .init(count: 1, offsets: [0, 0], targets: [], initial: [1]),
                                  fairness: .init(strong: [], takes: [], enabled: []), stateRanks: [1], actionRanks: [1])
        let begin = Checker.StepInput.analyze(input: input, formula: [.init(kind: .always, children: 0)],
                                             safetyPrefixes: false, fairnessAvailable: true)
        let empty = SwiftTLA.Trace(path: [], loop: [], edges: [])
        let observation = Checker.StepInput.observedLeaf(node:
            .init(kind: .always, children: 0, states: [true], moves: [], trigger: []))
        #expect(throws: ComposedRefusal.self) { _ = try run.ask(observation) }
        #expect(throws: ComposedRefusal.self) {
            _ = try run.ask(.analyze(input: input, formula: [.init(kind: .collected, children: 0)],
                                     safetyPrefixes: false, fairnessAvailable: true))
        }
        let question = try run.ask(begin)
        #expect(question == .evaluate(index: 1, on: .init(members: [true]), safety: false))
        #expect(throws: ComposedRefusal.self) { _ = try run.ask(begin) }
        #expect(throws: ComposedRefusal.self) { _ = try run.ask(.observedPrefix(prefix: empty)) }
        for invalid in [TemporalNode(kind: .always, children: 1, states: [true], moves: [], trigger: []),
                        TemporalNode(kind: .always, children: 0, states: [], moves: [], trigger: []),
                        TemporalNode(kind: .always, children: 0, states: [true], moves: [true], trigger: [])] {
            #expect(throws: ComposedRefusal.self) { _ = try run.ask(.observedLeaf(node: invalid)) }
        }
        guard case .analysis(let result) = try run.ask(observation) else {
            Issue.record("The pending observation was lost")
            return
        }
        #expect(result.status == .satisfied && result.trace == empty)
        #expect(throws: ComposedRefusal.self) { _ = try run.ask(observation) }
    }

    @Test("Retaining the checker struct gives the same ordered outputs as a stored machine")
    func heldReplies() throws {
        let configuration = Checker.Configuration(
            budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0, shorterStops: false,
            stopOnViolation: true, stopOnReachability: false, retainGraph: false, temporalClaims: 0)
        var machine = try _CheckedSubject<Checker>(configuredWith: configuration)
        var held = CheckerRun(configuration: configuration)
        func compare(_ input: _CheckedSubject<Checker>.Action, _ reply: Checker.StepInput) throws {
            let expected = try machine.sendTakingOnlyOutcome(input)
            let actual = try held.send(reply)
            #expect(actual == expected)
            let model = try machine._systemModelForStep()
            #expect(model.paths.phase == .idle && model.judge.phase == .idle)
        }
        try compare(.start, .start)
        let empty = FieldSet(members: [])
        try compare(.arrive(changed: empty, containsGoal: empty, permitted: true),
                    .arrive(changed: empty, containsGoal: empty, permitted: true))
        try compare(.constraint(holds: true), .constraint(holds: true))
        try compare(.observedGoals(found: .init(members: [false])), .observedGoals(found: .init(members: [false])))
        try compare(.safety(broken: .init(members: [true])), .safety(broken: .init(members: [true])))
    }

    @Test("Safety outranks a simultaneous goal, and either result stops before admission")
    func orderedFindings() throws {
        var both = try started(violations: true, goals: true)
        let result = try initial(&both, goal: true, broken: true)
        #expect(result == [.found(number: 1), .finished(outcome: .violation)])
        var goals = try started(goals: true)
        let reached = try initial(&goals, goal: true, broken: true)
        #expect(reached == [.found(number: 1), .finished(outcome: .reachability)])
    }

    private func probingShorterStop() throws -> _CheckedSubject<Checker> {
        var checker = try started(violations: true, shorter: true)
        for _ in 0..<3 { try admitStart(&checker) }
        let expand = try checker.send(.initialsDone)
        #expect(expand == [.expand(state: .init(number: 1))])
        _ = try checker.send(.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true))
        _ = try checker.send(.identity(seen: 0, moved: false))
        _ = try checker.send(.constraint(holds: true))
        _ = try checker.send(.observedGoals(found: .init(members: [false])))
        let first = try checker.send(.safety(broken: .init(members: [true])))
        #expect(first == [.found(number: 1), .probeStop(state: .init(number: 2))])
        return checker
    }

    @Test("A shorter deadlock is sought only among the remaining sources at the same level")
    func shorterStop() throws {
        var checker = try probingShorterStop()
        let later = try checker.send(.checkedStop(stopped: false))
        #expect(later == [.probeStop(state: .init(number: 3))])
        let done = try checker.send(.checkedStop(stopped: true))
        #expect(done == [.finished(outcome: .violation)])
    }

    @Test("A fault during a shorter-stop probe preserves the reported finding and closes the probe")
    func failedProbe() throws {
        var checker = try probingShorterStop()
        let done = try checker.send(.evaluationFailed)
        #expect(done == [.finished(outcome: .evaluationFailure)])
        let model = try checker._liveState
        #expect(model.findings.sources == [1])
        #expect(model.findings.lead == 1)
        #expect(model.findings.leadStop == 0 && model.findings.stop == 0)
        #expect(!model.explore.exploration.visiting && !model.explore.exploration.violationHeld)
        #expect(throws: GeneratedMachineError.self) { _ = try checker.send(.checkedStop(stopped: true)) }
        #expect(throws: GeneratedMachineError.self) { _ = try checker.send(.checkedStop(stopped: false)) }
        #expect(throws: GeneratedMachineError.self) { _ = try checker.send(.evaluationFailed) }
    }

    @Test("A fault stops the first source without a deadlock or graph", arguments: [false, true])
    func failedSource(graph: Bool) throws {
        var checker = try started(violations: true, graph: graph)
        try admitStart(&checker)
        _ = try checker.send(.initialsDone)
        let done = try checker.send(.evaluationFailed)
        #expect(done == [.finished(outcome: .evaluationFailure)])
        #expect(throws: GeneratedMachineError.self) {
            _ = try checker.send(.expanded(stoppedWithMoves: false, stoppedWithout: true))
        }
        let model = try checker._liveState
        #expect(model.explore.stop == 0 && model.explore.occurrences == 0)
        #expect(model.graph.count == 0)
    }

    @Test("A failed start cannot be replaced by an empty batch or a later goal", arguments: [false, true])
    func failedInitial(hasStart: Bool) throws {
        var checker = try started(goals: true)
        if hasStart { try admitStart(&checker) }
        let result = try checker.send(.evaluationFailed)
        #expect(result == [.finished(outcome: .evaluationFailure)])
        #expect(throws: GeneratedMachineError.self) { _ = try checker.send(.initialsDone) }
        #expect(throws: GeneratedMachineError.self) {
            _ = try checker.send(.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true))
        }
        #expect(throws: GeneratedMachineError.self) { _ = try checker.send(.observedGoals(found: .init(members: [true]))) }
        let model = try checker._liveState
        #expect(model.explore.exploration.discovered == (hasStart ? 1 : 0))
        #expect(model.explore.met.members == [false])
        #expect(model.explore.exploration.outcome == .evaluationFailure)
    }

    @Test("The checker replays a violation before asking for the next temporal claim")
    func temporalClaimOrder() throws {
        var checker = try _CheckedSubject<Checker>(configuredWith: .init(
            budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0, shorterStops: false,
            stopOnViolation: false, stopOnReachability: false, retainGraph: true, temporalClaims: 2))
        _ = try checker.send(.start)
        try admitStart(&checker)
        _ = try checker.send(.initialsDone)
        let request = try checker.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let questions = try checker.send(.sealed(graph: StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1]), projected: []))
        #expect(questions.last == .temporalClaim(number: ClaimID(number: 1)))
        let asking = try checker._liveState
        #expect(asking.temporalOrder && asking.claim == 1 && asking.temporalStatus == .satisfied)
        let trace = Trace(path: [1], loop: [1], edges: [0])
        let first = try checker.send(.judged(status: .violated, trace: trace))
        #expect(first == [.temporalVerdict(claim: ClaimID(number: 1), status: .violated, trace: trace),
                          .temporalClaim(number: ClaimID(number: 2))])
        let next = try checker._liveState
        #expect(next.temporalOrder && next.claim == 2 && next.temporalStatus == .violated)
        let empty = Trace(path: [], loop: [], edges: [])
        let last = try checker.send(.judged(status: .satisfied, trace: empty))
        #expect(last.first == .temporalVerdict(claim: ClaimID(number: 2), status: .satisfied, trace: empty))
        guard case .verdict(.broken(let witness), _) = last.last else { Issue.record("Lost the first violation"); return }
        #expect(witness == trace)
        let done = try checker._liveState
        #expect(done.temporalOrder && done.claim == 0 && done.temporalStatus == .violated)
    }

    @Test("Only a full graph check asks for findings and replay")
    func graphPolicy() throws {
        for graph in [false, true] {
            var checker = try started(graph: graph)
            try admitStart(&checker)
            _ = try checker.send(.initialsDone)
            _ = try checker.send(.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true))
            let edge = try checker.send(.identity(seen: 1, moved: false))
            #expect(edge == [.retained(state: .init(number: 1))])
            let done = try checker.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
            if graph {
                try #require(done == [.topology])
                let report = try checker.send(.sealed(graph: StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [1]), projected: []))
                guard case .findings = report.first else { Issue.record("Expected findings"); return }
                #expect(try checker._liveState.graph.targets == [1])
            } else {
                #expect(done == [.finished(outcome: .exhausted)])
                let model = try checker._liveState
                #expect(model.explore.streamsWithoutEdges)
                #expect(model.explore.roots == 0 && model.explore.occurrences == 0 && model.explore.redirects == 0)
                #expect(model.graph == StateGraph(count: 0, offsets: [0], targets: [], initial: []))
                #expect(model.projected.isEmpty)
            }
        }
    }
}
