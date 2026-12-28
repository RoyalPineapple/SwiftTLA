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

    private let none = Trace(path: [], loop: [], edges: [])

    /// Distinct self-loops expose any replacement of the first witness.
    private func ready() throws -> Checker.Machine {
        var machine = try Checker.Machine.makeMachine(configuration: .init(
            budget: 2, goals: 1, invariants: 1, usesView: false, frozenFields: 0, shorterStops: false,
            stopOnViolation: false, stopOnReachability: false, retainGraph: true, temporalClaims: 3))
        let arrival = Checker.Machine.Action.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true)
        _ = try machine.send(.start)
        _ = try machine.send(arrival)
        _ = try machine.send(.constraint(holds: true))
        _ = try machine.send(.observedGoals(found: .init(members: [false])))
        _ = try machine.send(.safety(broken: .init(members: [false])))
        _ = try machine.send(.identity(seen: 0, moved: false))
        _ = try machine.send(.initialsDone)
        for _ in 1...3 {
            _ = try machine.send(arrival)
            _ = try machine.send(.identity(seen: 1, moved: false))
        }
        let request = try machine.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let row = StateGraph(count: 1, offsets: [0, 3], targets: [1, 1, 1], initial: [1])
        let messages = try machine.send(.sealed(graph: row, projected: []))
        try #require(messages.last == .temporalClaim(number: ClaimID(number: 1)))
        return machine
    }

    /// The observer has the full answer history, including each distinct occurrence.
    private func expected(_ answers: [TemporalStatus]) -> (TemporalStatus, Trace, Verdict) {
        if let position = answers.firstIndex(of: .violated) {
            let first = Trace(path: [1], loop: [1], edges: [position + 1])
            return (.violated, first, .broken(trace: first))
        }
        if answers.contains(.unavailable) { return (.unavailable, none, .undecided(reason: .temporalClaimsUnchecked)) }
        if answers.contains(.vacuous) { return (.vacuous, none, .undecided(reason: .noFairBehavior)) }
        return (.satisfied, none, .holds)
    }

    @Test("The result after every answer agrees with published history in all 64 orders")
    func orderedAnswers() throws {
        let start = try ready()
        for first in TemporalStatus.allCases {
            for second in TemporalStatus.allCases {
                for third in TemporalStatus.allCases {
                    try verify([first, second, third], from: start)
                }
            }
        }
    }

    private func verify(_ answers: [TemporalStatus], from start: Checker.Machine) throws {
        var machine = start
        let root = StateID(number: 1)
        for (index, status) in answers.enumerated() {
            let number = index + 1
            let evidence = status == .violated ? Trace(path: [1], loop: [1], edges: [number]) : none
            var events = try machine.send(.judged(status: status, trace: evidence))
            if status == .violated {
                try #require(events == [.confirm(from: root, to: root, edge: number)])
                let waiting = try machine._liveState
                let before = expected(Array(answers.prefix(index)))
                try #require(waiting.claim == -number && waiting.replay.replaying)
                #expect(waiting.temporalStatus == before.0 && waiting.temporalTrace == before.1)
                events = try machine.send(.stepped(taken: true))
            }
            let after = expected(Array(answers.prefix(number)))
            let answer = Checker.Output.temporalVerdict(claim: .init(number: number), status: status, trace: evidence)
            let current = try machine._liveState
            #expect(current.temporalStatus == after.0 && current.temporalTrace == after.1)
            if number < answers.count {
                #expect(current.claim == number + 1)
                #expect(events == [answer, .temporalClaim(number: .init(number: number + 1))])
            } else {
                #expect(current.claim == 0)
                #expect(events == [answer, .verdict(verdict: after.2,
                    goals: .init(reached: .init(members: [false]), searchedAll: true))])
            }
        }
    }

    @Test("A rejected second confirmation cannot publish or accept a late reply")
    func rejectedAfterAnAnswer() throws {
        var machine = try ready()
        _ = try machine.send(.judged(status: .unavailable, trace: none))
        let candidate = Trace(path: [1], loop: [1], edges: [2])
        let waiting = try machine.send(.judged(status: .violated, trace: candidate))
        let root = StateID(number: 1)
        try #require(waiting == [.confirm(from: root, to: root, edge: 2)])
        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.self) { _ = try machine.send(.judged(status: .satisfied, trace: none)) }
        #expect(machine.snapshot == before)
        let failure = try machine.send(.stepped(taken: false))
        try #require(failure == [.checkerBug])
        let model = try machine._liveState
        #expect(!model.replay.replaying && model.temporalStatus == .unavailable && model.temporalTrace == none)
        let after = machine.snapshot
        for answer in [false, true] {
            #expect(throws: GeneratedMachineError.self) { _ = try machine.send(.stepped(taken: answer)) }
            #expect(machine.snapshot == after)
        }
        #expect(throws: GeneratedMachineError.self) { _ = try machine.send(.judged(status: .violated, trace: candidate)) }
        #expect(machine.snapshot == after)
    }
}
