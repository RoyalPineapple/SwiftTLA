import Testing
@testable import SwiftTLA

struct FiniteArrivalTests {
    private let empty = FieldSet(members: [])

    @Test("The authored owner checks the actual reply widths, even outside the open example domains")
    func variableReplyDomains() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 2, invariants: 2,
            usesView: false, frozenFields: 2, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 2))
        let fields = FieldSet(members: [false, false])
        let goals = GoalSet(members: [false, false])
        let arrival = Checker.StepInput.arrive(changed: fields, containsGoal: fields, permitted: true)
        func refused(_ reply: Checker.StepInput) {
            let before = run.checker
            #expect(throws: ComposedRefusal.self) { _ = try run.send(reply) }
            #expect(run.checker._sameTurnState(as: before))
            #expect(run.checker._said.isEmpty)
        }
        refused(.scopes(finite: .init(members: [true]), moves: .init(members: [false])))
        _ = try run.send(.scopes(finite: .init(members: [true, false]), moves: .init(members: [false, false])))
        _ = try run.send(.start)
        refused(.arrive(changed: empty, containsGoal: fields, permitted: true))
        refused(.arrive(changed: fields, containsGoal: empty, permitted: true))
        _ = try run.send(arrival)
        _ = try run.send(.constraint(holds: false))
        refused(.observedGoals(found: .init(members: [true])))
        _ = try run.send(.observedGoals(found: goals))
        refused(.safety(broken: .init(members: [true])))
        let pass = Checker.StepInput.safety(broken: .init(members: [false, false]))
        #expect(try run.send(pass) == [.temporal])
        refused(.observedBoundary(failed: .init(members: [true]), leading: .init(members: [true])))
        refused(.observedBoundary(failed: .init(members: [false, true]), leading: .init(members: [false, true])))
        refused(.observedBoundary(failed: goals, leading: .init(members: [true, false])))
        refused(.observedBoundary(failed: goals, leading: .init(members: [false])))
        #expect(try run.send(.observedBoundary(failed: goals, leading: goals)) == [.skipped])
        for reply in [arrival, .constraint(holds: true), .observedGoals(found: goals), pass] {
            _ = try run.send(reply)
        }
        refused(.identity(seen: -1, moved: false))
        refused(.identity(seen: 1, moved: false))
        #expect(try run.send(.identity(seen: 0, moved: false)) == [.admitted(state: .init(number: 1))])
    }

    @Test("The first admitted representative closes a row once, including a partial row on budget exhaustion")
    func interruptedRow() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        let claims = [Checker.StepInput.constraint(holds: true), .observedGoals(found: .init(members: [false])),
                      .safety(broken: .init(members: [false]))]
        _ = try run.send(.start)
        for seen in [0, 1] {
            _ = try run.send(arrival)
            for claim in claims { _ = try run.send(claim) }
            let answer = try run.send(.identity(seen: seen, moved: false))
            if seen == 0 {
                try #require(answer == [.admitted(state: .init(number: 1))])
            } else {
                try #require(answer == [.retained(state: .init(number: 1))])
            }
        }
        let source = try run.send(.initialsDone)
        try #require(source == [.expand(state: .init(number: 1))])

        let partial = StateGraph(count: 2, offsets: [0, 1, 1], targets: [2], initial: [1])
        for number in [2, 3] {
            _ = try run.send(arrival)
            _ = try run.send(.identity(seen: 0, moved: false))
            var answer: [Checker.Output] = []
            for claim in claims { answer = try run.send(claim) }
            if number == 2 {
                try #require(answer == [.admitted(state: .init(number: 2))])
                #expect(throws: ComposedRefusal.self) { _ = try run.send(.sealed(graph: partial, projected: [])) }
            } else {
                try #require(answer == [.topology])
            }
        }

        // The rejected state did not get a slot. The unvisited second row must be empty.
        let badRow = StateGraph(count: 2, offsets: [0, 0, 1], targets: [2], initial: [1])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.sealed(graph: badRow, projected: [])) }
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.sealed(graph: partial, projected: [1])) }
        #expect(run.exploredGraph.count == 0 && !run.searchedAll)
        let done = try run.send(.sealed(graph: partial, projected: []))
        try #require(done == [
            .findings(findings: .init(sources: [], firstBreaks: [0], stop: 0, lead: 0, leadStop: 0)),
            .verdict(verdict: .undecided(reason: .stateLimit),
                     goals: .init(reached: .init(members: [false]), searchedAll: false))
        ])
        #expect(run.exploredGraph == partial && !run.searchedAll)
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.sealed(graph: partial, projected: [])) }
        #expect(throws: ComposedRefusal.self) {
            _ = try run.send(.judged(status: .satisfied, trace: .init(path: [], loop: [], edges: [])))
        }
    }

    @Test("A late evaluation fault ends the search before publication even after committed moves")
    func failedRowCannotPublish() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        for reply in [Checker.StepInput.start, arrival, .constraint(holds: true),
                      .observedGoals(found: .init(members: [false])), .safety(broken: .init(members: [false])),
                      .identity(seen: 0, moved: false), .initialsDone, arrival] {
            _ = try run.send(reply)
        }
        let committed = try run.send(.identity(seen: 1, moved: false))
        try #require(committed == [.retained(state: .init(number: 1))])
        let result = try run.send(.evaluationFailed)
        #expect(result == [.finished(outcome: .evaluationFailure)])
        #expect(throws: ComposedRefusal.self) {
            _ = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: true))
        }
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.evaluationFailed) }
        #expect(throws: ComposedRefusal.self) { _ = try run.send(arrival) }
        let prefix = StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [1])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.sealed(graph: prefix, projected: [])) }
        #expect(run.exploredGraph.count == 0 && !run.searchedAll)
    }

    @Test("An explorer with no safety slots cannot request a move answer")
    func zeroSlots() throws {
        var search = Explore(budget: 2, goals: 0, invariants: 0, usesView: false,
                             frozenFields: 0, shorterStops: false, stopOnViolation: true,
                             stopOnReachability: false, retainGraph: true)
        try search.start()
        try search.arrive(changed: empty, containsGoal: empty, permitted: true)
        try search.constraint(holds: true)
        try search.observedGoals(found: .init(members: []))
        try search.safety(broken: .init(members: []))
        try search.identity(seen: 0, moved: false)
        try search.initialsDone()
        try search.arrive(changed: empty, containsGoal: empty, permitted: true)
        let before = search._said
        #expect(throws: Refusal.self) { try search.reviewMove(seen: 1) }
        #expect(throws: Refusal.self) { try search.identity(seen: -1, moved: false) }
        #expect(search._said == before)
        #expect(search.arrival.phase == .identity)
        #expect(search.occurrences == 0)
        try search.identity(seen: 1, moved: false)
        #expect(search.occurrences == 1)
        #expect(search._said == before + [.retained(state: .init(number: 1))])
    }

    @Test("An exact repeat asks only for the reserved move bit and commits the occurrence once")
    func repeatedMove() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 0, invariants: 2,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: true,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        let pass = Checker.StepInput.safety(broken: .init(members: [false, false]))
        let stateFailure = Checker.StepInput.safety(broken: .init(members: [true, false]))
        #expect(throws: ComposedRefusal.self) {
            _ = try run.send(.scopes(finite: .init(members: [false]), moves: .init(members: [true])))
        }
        for reply in [Checker.StepInput.scopes(finite: .init(members: [true]), moves: .init(members: [true])), .start, arrival,
                      .constraint(holds: true), .observedGoals(found: .init(members: [])), pass,
                      .identity(seen: 0, moved: false), .initialsDone, arrival] {
            _ = try run.send(reply)
        }
        #expect(throws: ComposedRefusal.self) { _ = try run.send(pass) }
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.identity(seen: 2, moved: false)) }
        let question = try run.send(.identity(seen: 1, moved: false))
        #expect(question == [.invariants])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(stateFailure) }
        let answer = try run.send(pass)
        #expect(answer == [.retained(state: .init(number: 1))])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(pass) }
        let request = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let row = StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [1])
        _ = try run.send(.sealed(graph: row, projected: []))
        #expect(run.exploredGraph == row)
    }

    private func settleStarts(failed: Bool, leading: Bool = true) throws -> CheckerRun {
        var run = CheckerRun(configuration: .init(budget: 3, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let allowed = GoalSet(members: [true])
        _ = try run.send(.scopes(finite: allowed, moves: .init(members: [false])))
        _ = try run.send(.start)
        _ = try run.send(.arrive(changed: empty, containsGoal: empty, permitted: true))
        let excluded = try run.send(.constraint(holds: false))
        #expect(excluded.last == .reachability)
        _ = try run.send(.observedGoals(found: .init(members: [false])))
        let probing = try run.send(.safety(broken: .init(members: [false])))
        #expect(probing.last == .temporal)
        _ = try run.send(.observedBoundary(failed: .init(members: [failed]), leading: .init(members: [failed && leading])))
        for input in [Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true),
                      .constraint(holds: true), .observedGoals(found: .init(members: [false])),
                      .safety(broken: .init(members: [false])), .identity(seen: 0, moved: false),
                      .initialsDone] {
            _ = try run.send(input)
        }
        let request = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(request == [.topology])
        let claims = try run.send(.sealed(graph: StateGraph(count: 1, offsets: [0, 0], targets: [], initial: [1]), projected: []))
        #expect(claims.last == .temporalClaim(number: .init(number: 1)))
        return run
    }

    @Test("The declared finite claim consumes one completed prefix before its independent confirmation")
    func foldedPrefix() throws {
        var run = try settleStarts(failed: false)
        let input = TemporalGraph(graph: run.exploredGraph, fairness: .init(strong: [], takes: [], enabled: []),
                                  stateRanks: [1], actionRanks: [1])
        let query = Checker.StepInput.analyze(input: input, formula: [.init(kind: .collected, children: 0)],
                                             safetyPrefixes: true, fairnessAvailable: false)
        let request = try run.send(query)
        try #require(request == [.evaluate(index: 1, on: .init(members: []), safety: true)])
        let prefix = Trace(path: [1], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: prefix, boundary: 0)) }
        let observation = Checker.StepInput.observedPrefix(prefix: prefix)
        let result = try run.send(observation)
        #expect(result == [.analysis(result: .init(status: .violated, trace: prefix, conjunct: 0,
                                                   fair: [], rejected: [], reportsFairness: false))])
        #expect(run.waitingClaim == 1 && run.checker.judge.paths.queue.isEmpty)
        #expect(throws: ComposedRefusal.self) { _ = try run.send(observation) }
        let verdict = try run.send(.checkedPrefix(trace: prefix, boundary: 0))
        #expect(verdict.first == .temporalVerdict(claim: .init(number: 1), status: .violated, trace: prefix))
    }

    @Test("After an earlier fair violation the checker refuses another analysis or a replacement prefix")
    func fairFindingCannotBeReplaced() throws {
        var run = try settleStarts(failed: true, leading: false)
        let input = TemporalGraph(graph: run.exploredGraph, fairness: .init(strong: [], takes: [], enabled: []),
                                  stateRanks: [1], actionRanks: [1])
        let query = Checker.StepInput.analyze(input: input, formula: [.init(kind: .eventually, children: 0)],
                                             safetyPrefixes: true, fairnessAvailable: true)
        let request = try run.send(query)
        guard case .evaluate(1, _, _) = request.first else { Issue.record("Missing fair predicate request"); return }
        let answer = try run.send(.observedLeaf(node: .init(kind: .eventually, children: 0, states: [false], moves: [], trigger: [])))
        let lasso = Trace(path: [1], loop: [1], edges: [0])
        guard case .analysis(let result) = answer.first else { Issue.record("Missing analysis"); return }
        try #require(result.status == .violated && result.trace == lasso)
        let outside = Trace(path: [], loop: [], edges: [])
        let root = Trace(path: [1], loop: [], edges: [])
        for wrong in [query, .checkedPrefix(trace: outside, boundary: 1), .checkedPrefix(trace: root, boundary: 0),
                      .judged(status: .satisfied, trace: outside)] {
            #expect(throws: ComposedRefusal.self) { _ = try run.send(wrong) }
        }
        let verdict = try run.send(.judged(status: .violated, trace: lasso))
        #expect(verdict.first == .temporalVerdict(claim: .init(number: 1), status: .violated, trace: lasso))
    }

    @Test("An excluded start is observed without a fabricated graph state")
    func excludedRoot() throws {
        var run = try settleStarts(failed: true)
        #expect(run.exploredGraph.initial == [1])
        let outside = Trace(path: [], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.judged(status: .satisfied, trace: outside)) }
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: outside, boundary: 2)) }
        let verdict = try run.send(.checkedPrefix(trace: outside, boundary: 1))
        #expect(verdict.first == .temporalVerdict(claim: .init(number: 1), status: .violated, trace: outside))
        #expect(verdict.last == .verdict(verdict: .broken(trace: outside),
            goals: .init(reached: .init(members: [false]), searchedAll: true)))
    }

    @Test("An arrival without a broken predicate cannot be spent as excluded evidence")
    func noReceipt() throws {
        var run = try settleStarts(failed: false)
        let empty = Trace(path: [], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: empty, boundary: 1)) }
        let trace = Trace(path: [1], loop: [], edges: [])
        let stutter = Trace(path: [1, 1], loop: [], edges: [0])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: stutter, boundary: 0)) }
        let verdict = try run.send(.checkedPrefix(trace: trace, boundary: 0))
        #expect(verdict.first == .temporalVerdict(claim: .init(number: 1), status: .violated, trace: trace))
    }

    @Test("The second finite claim failed at the second excluded start. Nothing was retained or confirmed")
    func onlyRawStarts() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 2))
        _ = try run.send(.scopes(finite: .init(members: [false, true]), moves: .init(members: [false, false])))
        _ = try run.send(.start)
        for failed in [false, true] {
            _ = try run.send(.arrive(changed: empty, containsGoal: empty, permitted: true))
            _ = try run.send(.constraint(holds: false))
            _ = try run.send(.observedGoals(found: .init(members: [false])))
            _ = try run.send(.safety(broken: .init(members: [false])))
            #expect(throws: ComposedRefusal.self) {
                _ = try run.send(.observedBoundary(failed: .init(members: [true, false]), leading: .init(members: [true, false])))
            }
            _ = try run.send(.observedBoundary(failed: .init(members: [false, failed]), leading: .init(members: [false, failed])))
        }
        let question = try run.send(.initialsDone)
        #expect(question == [.temporalClaim(number: .init(number: 2))])
        #expect(run.exploredGraph == StateGraph(count: 0, offsets: [0], targets: [], initial: []))
        let prefix = Trace(path: [], loop: [], edges: [])
        for bad in [Checker.StepInput.checkedPrefix(trace: prefix, boundary: 1),
                    .checkedPrefix(trace: prefix, boundary: 0),
                    .checkedPrefix(trace: .init(path: [0], loop: [], edges: []), boundary: 2),
                    .checkedPrefix(trace: .init(path: [1], loop: [], edges: []), boundary: 2),
                    .checkedPrefix(trace: .init(path: [], loop: [], edges: [0]), boundary: 2),
                    .checkedPrefix(trace: .init(path: [], loop: [0], edges: [0]), boundary: 2),
                    .judged(status: .satisfied, trace: prefix), .judged(status: .vacuous, trace: prefix),
                    .stepped(taken: true)] {
            #expect(throws: ComposedRefusal.self) { _ = try run.send(bad) }
        }
        let result = try run.send(.checkedPrefix(trace: prefix, boundary: 2))
        #expect(result == [.temporalVerdict(claim: .init(number: 2), status: .violated, trace: prefix),
                           .finished(outcome: .violation)])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: prefix, boundary: 2)) }
    }

    @Test("Only the redirected occurrence is ineligible, even between two equal physical moves", arguments: [1, 2, 3])
    func adjacentViewHits(_ slot: Int) throws {
        // Preserve the two-slot control. The three-slot rows select each side of the redirected hit.
        let count = slot == 2 ? 2 : 3
        let projected = count - 1
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: true, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        for reply in [Checker.StepInput.scopes(finite: .init(members: [true]), moves: .init(members: [false])), .start, arrival,
                      .constraint(holds: true), .identity(seen: 0, moved: false),
                      .observedGoals(found: .init(members: [false])), .safety(broken: .init(members: [false])),
                      .initialsDone] {
            _ = try run.send(reply)
        }

        // Every retained occurrence names the same pair of endpoints.
        for edge in 1...count {
            _ = try run.send(arrival)
            _ = try run.send(.constraint(holds: true))
            let answer = try run.send(.identity(seen: 1, moved: edge == projected))
            if edge == projected {
                try #require(answer == [.probeTemporal])
                let retained = try run.send(.observedBoundary(failed: .init(members: [false]), leading: .init(members: [false])))
                try #require(retained == [.retained(state: .init(number: 1))])
            } else {
                try #require(answer == [.retained(state: .init(number: 1))])
            }
        }
        #expect(run.checkedVisit == count + 1)
        let handoff = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(handoff == [.topology])
        let wanted = StateGraph(count: 1, offsets: [0, count], targets: Array(repeating: 1, count: count), initial: [1])
        let questions = try run.send(.sealed(graph: wanted, projected: [projected]))
        try #require(questions.last == .temporalClaim(number: .init(number: 1)))
        #expect(run.exploredGraph == wanted)

        let redirect = Trace(path: [1, 1], loop: [], edges: [projected])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: redirect, boundary: 0)) }
        let physical = Trace(path: [1, 1], loop: [], edges: [slot])
        let request = try run.send(.checkedPrefix(trace: physical, boundary: 0))
        let root = StateID(number: 1)
        try #require(request == [.confirm(from: root, to: root, edge: slot)])
        let result = try run.send(.stepped(taken: true))
        #expect(result.first == .temporalVerdict(claim: .init(number: 1), status: .violated, trace: physical))
    }

    @Test("Refusing a second arrival leaves the pending boundary and its original visit number intact")
    func duplicateArrival() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: true, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        _ = try run.send(.scopes(finite: .init(members: [true]), moves: .init(members: [false])))
        _ = try run.send(.start)
        _ = try run.send(arrival)
        _ = try run.send(.constraint(holds: false))
        _ = try run.send(.observedGoals(found: .init(members: [false])))
        let probe = try run.send(.safety(broken: .init(members: [false])))
        try #require(probe == [.temporal])
        #expect(run.checkedVisit == 1)
        #expect(throws: ComposedRefusal.self) { _ = try run.send(arrival) }
        #expect(run.checkedVisit == 1)
        _ = try run.send(.observedBoundary(failed: .init(members: [true]), leading: .init(members: [true])))
        _ = try run.send(.initialsDone)
        let prefix = Trace(path: [], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: prefix, boundary: 2)) }
        let result = try run.send(.checkedPrefix(trace: prefix, boundary: 1))
        #expect(result == [.temporalVerdict(claim: .init(number: 1), status: .violated, trace: prefix),
                           .finished(outcome: .violation)])
    }

    @Test("An excluded start's failed receipt outlives a later confirmed fair cycle")
    func emptyWitnessLeads() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 2))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        _ = try run.send(.scopes(finite: .init(members: [true, false]), moves: .init(members: [false, false])))
        _ = try run.send(.start)
        for admitted in [false, true] {
            _ = try run.send(arrival)
            _ = try run.send(.constraint(holds: admitted))
            _ = try run.send(.observedGoals(found: .init(members: [false])))
            let review = try run.send(.safety(broken: .init(members: [false])))
            if admitted {
                try #require(review == [.lookUpIdentity])
                _ = try run.send(.identity(seen: 0, moved: false))
            } else {
                try #require(review == [.temporal])
                _ = try run.send(.observedBoundary(failed: .init(members: [true, false]), leading: .init(members: [true, false])))
            }
        }
        _ = try run.send(.initialsDone)
        _ = try run.send(arrival)
        let retained = try run.send(.identity(seen: 1, moved: false))
        try #require(retained == [.retained(state: .init(number: 1))])
        let handoff = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(handoff == [.topology])
        let row = StateGraph(count: 1, offsets: [0, 1], targets: [1], initial: [1])
        let questions = try run.send(.sealed(graph: row, projected: []))
        try #require(Array(questions.suffix(2)) == [
            .fairness(graph: .init(count: 1, offsets: [0, 1], targets: [1], initial: [1])),
            .temporalClaim(number: .init(number: 1))
        ])
        let outside = Trace(path: [], loop: [], edges: [])
        let later = Trace(path: [1], loop: [1], edges: [1])
        let next = try run.send(.checkedPrefix(trace: outside, boundary: 1))
        try #require(next == [
            .temporalVerdict(claim: .init(number: 1), status: .violated, trace: outside),
            .temporalClaim(number: .init(number: 2))
        ])
        let input = TemporalGraph(graph: row, fairness: .init(strong: [], takes: [], enabled: []),
                                  stateRanks: [1], actionRanks: [2, 1])
        #expect(throws: ComposedRefusal.self) {
            _ = try run.send(.analyze(input: input, formula: [.init(kind: .collected, children: 0)],
                                      safetyPrefixes: true, fairnessAvailable: true))
        }
        let request = try run.send(.judged(status: .violated, trace: later))
        let retainedRoot = StateID(number: 1)
        try #require(request == [.confirm(from: retainedRoot, to: retainedRoot, edge: 1)])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: outside, boundary: 1)) }
        let published = try run.send(.stepped(taken: true))
        #expect(published == [
            .temporalVerdict(claim: .init(number: 2), status: .violated, trace: later),
            .verdict(verdict: .broken(trace: outside), goals: .init(reached: .init(members: [false]), searchedAll: true))
        ])
    }
}
