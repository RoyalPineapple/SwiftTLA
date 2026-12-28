@_spi(Checking) @testable import SwiftTLA
import Testing

/// The observer sees the output before any report projects it to a state or an ordinal.
/// These are the three line graphs used by the independent publication mutations.
struct PublishedEvidenceTests {
    private enum Observation: Equatable {
        case found(Int)
        case confirm(Int, Int, Int)
        case finding(Int, Trace)
        case stopped(Int, Trace)
        case broken(Trace)
    }

    private func observe(count: Int, bad: Int?, budget: Int) throws -> [Observation] {
        var run = CheckerRun(configuration: .init(budget: budget, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 0))
        var state = 0
        var source = 0
        var initial: [Int] = []
        var targets: [Int] = []
        var offsets = [0]
        var observed: [Observation] = []
        var pending: [Checker.Output] = []
        func send(_ input: Checker.StepInput) throws {
            pending += try run.send(input)
        }
        func arrive(_ target: Int) throws {
            state = target
            try send(.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true))
        }
        func endRow() throws {
            if source == 0 { try send(.initialsDone) }
            else {
                try send(.expanded(stoppedWithMoves: false, stoppedWithout: bad == nil))
                offsets.append(targets.count)
            }
        }

        try send(.start)
        while !pending.isEmpty {
            switch pending.removeFirst() {
            case .initialStates: try arrive(1)
            case .expand(let current):
                source = current.number
                if source < count { try arrive(source + 1) } else { try endRow() }
            case .checkConstraint: try send(.constraint(holds: true))
            case .lookUpIdentity: try send(.identity(seen: 0, moved: false))
            case .probeTemporal, .temporal: try send(.probed)
            case .reachability: try send(.observedGoals(found: .init(members: [false])))
            case .invariants: try send(.safety(broken: .init(members: [state == bad])))
            case .admitted(let assigned):
                try #require(assigned.number == state)
                if source == 0 { initial.append(state) } else { targets.append(state) }
                try endRow()
            case .retained(let assigned):
                try #require(assigned.number == state)
                if source > 0 { targets.append(state) }
                try endRow()
            case .skipped: try endRow()
            case .topology:
                // The budget case can stop before the current row is closed.
                let admitted = min(count, budget)
                offsets.append(contentsOf: repeatElement(targets.count, count: admitted + 1 - offsets.count))
                try send(.sealed(graph: .init(count: admitted, offsets: offsets, targets: targets, initial: initial), projected: []))
            case .found(let number): observed.append(.found(number))
            case .findings: break
            case .confirm(let from, let to, let edge):
                observed.append(.confirm(from.number, to.number, edge))
                try send(.stepped(taken: from.number == 1 && to.number == 2 && edge == 1))
            case .finding(let number, let trace): observed.append(.finding(number, trace))
            case .stopped(let at, let trace): observed.append(.stopped(at.number, trace))
            case .verdict(.broken(let trace), _): observed.append(.broken(trace))
            default: Issue.record("Unexpected Checker output")
            }
        }
        return observed
    }

    @Test func stopAndVerdictBothPublishTheConfirmedPath() throws {
        let path = Trace(path: [1, 2], loop: [], edges: [1])
        let actual = try observe(count: 2, bad: nil, budget: 2)
        #expect(actual == [.confirm(1, 2, 1), .stopped(2, path), .broken(path)])
    }

    @Test func findingEndsAtTheSourceOfTheBadArrival() throws {
        let path = Trace(path: [1, 2], loop: [], edges: [1])
        let actual = try observe(count: 3, bad: 3, budget: 3)
        #expect(actual == [.found(1), .confirm(1, 2, 1), .finding(1, path), .broken(path)])
    }

    @Test func firstFindingWinsEvenWhenBudgetPreventsAdmission() throws {
        let path = Trace(path: [1], loop: [], edges: [])
        let actual = try observe(count: 2, bad: 2, budget: 1)
        #expect(actual == [.found(1), .finding(1, path), .broken(path)])
    }
}

extension PublishedEvidenceTests {
    /// Retained ordinals in arrival order are 1→2, 1→1, 2→1.
    /// Both swaps are in bounds. Only the middle slot can confirm a loop on 1.
    private func selfLoop(using slot: Int, afterPrefix: Bool = false, decline: Bool = false) throws -> [Checker.Output] {
        var run = CheckerRun(configuration: .init(budget: 3, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let empty = FieldSet(members: [])
        let arrive = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        _ = try run.send(.start)
        for _ in 1...2 {
            _ = try run.send(arrive)
            _ = try run.send(.constraint(holds: true))
            _ = try run.send(.observedGoals(found: .init(members: [false])))
            _ = try run.send(.safety(broken: .init(members: [false])))
            _ = try run.send(.identity(seen: 0, moved: false))
        }
        _ = try run.send(.initialsDone)
        let rows = [[2, 1], [1]]
        for row in rows {
            for target in row {
                _ = try run.send(arrive)
                let reply = try run.send(.identity(seen: target, moved: false))
                try #require(reply == [.retained(state: .init(number: target))])
            }
            let done = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
            if done == [.topology] {
                let snapshot = StateGraph(count: 2, offsets: [0, 2, 3], targets: rows.flatMap { $0 }, initial: [1, 2])
                let claims = try run.send(.sealed(graph: snapshot, projected: []))
                try #require(claims.last == .temporalClaim(number: .init(number: 1)))
            }
        }
        try #require(run.exploredGraph.offsets == [0, 2, 3])
        try #require(run.exploredGraph.targets == [2, 1, 1])
        let trace = Trace(path: afterPrefix ? [2, 1] : [1], loop: [1], edges: afterPrefix ? [3, slot] : [slot])
        var reply = try run.send(.judged(status: .violated, trace: trace))
        if afterPrefix {
            try #require(reply == [.confirm(from: .init(number: 2), to: .init(number: 1), edge: 3)])
            reply = try run.send(.stepped(taken: true))
        }
        if decline {
            try #require(reply == [.confirm(from: .init(number: 1), to: .init(number: 1), edge: 2)])
            reply = try run.send(.stepped(taken: false))
        }
        if reply == [.checkerBug] {
            // RefChecker.Replay enters terminal phase 4. A late answer cannot publish this witness.
            for taken in [true, false] {
                #expect(throws: ComposedRefusal.self) {
                    let late = try run.send(.stepped(taken: taken))
                    #expect(late.isEmpty)
                }
            }
        }
        return reply
    }

    @Test func replayChecksBothEndsBeforeAskingForConfirmation() throws {
        let one = StateID(number: 1)
        for afterPrefix in [false, true] {
            let correct = try selfLoop(using: 2, afterPrefix: afterPrefix)
            #expect(correct == [.confirm(from: one, to: one, edge: 2)])
            let declined = try selfLoop(using: 2, afterPrefix: afterPrefix, decline: true)
            #expect(declined == [.checkerBug])
            for wrong in [1, 3] {
                let refused = try selfLoop(using: wrong, afterPrefix: afterPrefix)
                #expect(refused == [.checkerBug])
            }
        }
    }

    @Test("The first stop and later shorter stop follow the finding, even when the last row exhausts the budget",
          arguments: [3, 4])
    func distinctStops(_ budget: Int) throws {
        var machine = CheckerRun(configuration: .init(budget: budget, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: true, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 0))
        let arrival = Checker.StepInput.arrive(changed: .init(members: []), containsGoal: .init(members: []), permitted: true)
        func review(_ bad: Bool) throws -> [Checker.Output] {
            _ = try machine.send(.constraint(holds: true))
            _ = try machine.send(.observedGoals(found: .init(members: [false])))
            return try machine.send(.safety(broken: .init(members: [bad])))
        }
        _ = try machine.send(.start)
        _ = try machine.send(arrival)
        _ = try review(false)
        _ = try machine.send(.identity(seen: 0, moved: false))
        _ = try machine.send(.initialsDone)
        for _ in 0..<2 {
            _ = try machine.send(arrival)
            _ = try machine.send(.identity(seen: 0, moved: false))
            _ = try review(false)
        }
        _ = try machine.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        _ = try machine.send(arrival)
        _ = try machine.send(.identity(seen: 0, moved: false))
        let broken = try review(true)
        // The child's admission is synchronous. Budget deferral is resolved after the finding.
        let found = Checker.Output.found(number: 1)
        let expected: [Checker.Output] = budget == 3 ? [found, .skipped] : [.admitted(state: .init(number: 4)), found]
        try #require(broken == expected)
        _ = try machine.send(.expanded(stoppedWithMoves: true, stoppedWithout: false))
        var reports = try machine.send(.expanded(stoppedWithMoves: false, stoppedWithout: true))
        if budget == 4 {
            try #require(reports == [.expand(state: .init(number: 4))])
            reports = try machine.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        }

        try #require(reports == [.topology])
        let graph = StateGraph(count: budget, offsets: budget == 4 ? [0, 2, 3, 3, 3] : [0, 2, 2, 2],
                               targets: budget == 4 ? [2, 3, 4] : [2, 3], initial: [1])
        reports = try machine.send(.sealed(graph: graph, projected: []))
        let root = StateID(number: 1)
        let two = StateID(number: 2), three = StateID(number: 3)
        let first = Trace(path: [1, 2], loop: [], edges: [1])
        let shorter = Trace(path: [1, 3], loop: [], edges: [2])
        let move = Checker.Output.confirm(from: root, to: two, edge: 1)
        try #require(reports == [
            .findings(findings: .init(sources: [2], firstBreaks: [1], stop: 2, lead: 0, leadStop: 3)), move
        ])
        let initialReport = machine.checker
        try #require(initialReport.tracing == 1)
        let finding = try machine.send(.stepped(taken: true))
        try #require(finding == [.finding(number: 1, trace: first), move])
        let firstStop = machine.checker
        try #require(firstStop.tracing == -2)
        let stop = try machine.send(.stepped(taken: true))
        try #require(stop == [.stopped(at: two, trace: first), .confirm(from: root, to: three, edge: 2)])
        let secondStop = machine.checker
        try #require(secondStop.tracing == -3)
        let final = try machine.send(.stepped(taken: true))
        #expect(final == [
            .stopped(at: three, trace: shorter),
            .verdict(verdict: .broken(trace: shorter), goals: .init(reached: .init(members: [false]), searchedAll: budget == 4))
        ])
        let done = machine.checker
        #expect(done.tracing == 0 && done.leadTrace == shorter)
        #expect(done.explore.exploration.outcome == (budget == 4 ? .exhausted : .stateLimit))
    }
}
