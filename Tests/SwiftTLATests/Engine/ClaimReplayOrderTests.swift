@_spi(Checking) @testable import SwiftTLA
import Testing

struct ClaimReplayOrderTests {
    @Test("Each violation waits for replay and the first confirmed witness wins")
    func parallelLoops() throws {
        var run = CheckerRun(configuration: .init(
            budget: 3, goals: 1, invariants: 1, usesView: false, frozenFields: 0, shorterStops: false,
            stopOnViolation: false, stopOnReachability: false, retainGraph: true, temporalClaims: 2))
        let empty = FieldSet(members: [])
        let arrive = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        for reply in [Checker.StepInput.start, arrive, .constraint(holds: true),
                      .observedGoals(found: .init(members: [false])), .safety(broken: .init(members: [false])),
                      .identity(seen: 0, moved: false), .initialsDone] {
            _ = try run.send(reply)
        }

        // Two actions return to the same state. Only the retained edge distinguishes the witnesses.
        for _ in 1...2 {
            _ = try run.send(arrive)
            let retained = try run.send(.identity(seen: 1, moved: false))
            try #require(retained == [.retained(state: .init(number: 1))])
        }
        let first = ClaimID(number: 1)
        let second = ClaimID(number: 2)
        let request = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let questions = try run.send(.sealed(graph: StateGraph(count: 1, offsets: [0, 2], targets: [1, 1], initial: [1]), projected: []))
        try #require(questions == [
            .findings(findings: .init(sources: [], firstBreaks: [0], stop: 0, lead: 0, leadStop: 0)),
            .fairness(graph: .init(count: 1, offsets: [0, 2], targets: [1, 1], initial: [1])),
            .temporalClaim(number: first)
        ])

        let state = StateID(number: 1)
        let earlier = Trace(path: [1], loop: [1], edges: [2])
        let later = Trace(path: [1], loop: [1], edges: [1])
        let waiting = try run.send(.judged(status: .violated, trace: earlier))
        try #require(waiting == [.confirm(from: state, to: state, edge: 2)])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.judged(status: .violated, trace: later)) }
        let next = try run.send(.stepped(taken: true))
        try #require(next == [
            .temporalVerdict(claim: first, status: .violated, trace: earlier),
            .temporalClaim(number: second)
        ])

        let replay = try run.send(.judged(status: .violated, trace: later))
        try #require(replay == [.confirm(from: state, to: state, edge: 1)])
        let result = try run.send(.stepped(taken: true))
        #expect(result == [
            .temporalVerdict(claim: second, status: .violated, trace: later),
            .verdict(verdict: .broken(trace: earlier), goals: .init(reached: .init(members: [false]), searchedAll: true))
        ])
    }
}
