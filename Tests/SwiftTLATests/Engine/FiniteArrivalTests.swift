import Testing
@testable import SwiftTLA

struct FiniteArrivalTests {
    private let empty = FieldSet(members: [])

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
        #expect(search.targets.isEmpty)
        try search.identity(seen: 1, moved: false)
        #expect(search.targets == [1])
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
            _ = try run.send(.scopes(finite: .init(members: [false]), moves: true))
        }
        for reply in [Checker.StepInput.scopes(finite: .init(members: [true]), moves: true), .start, arrival,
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
        #expect(answer == [.retained])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(pass) }
        #expect(run.currentGraph.targets == [1])
    }

    private func settleStarts(failed: Bool) throws -> CheckerRun {
        var run = CheckerRun(configuration: .init(budget: 3, goals: 1, invariants: 1,
            usesView: false, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let allowed = GoalSet(members: [true])
        _ = try run.send(.scopes(finite: allowed, moves: false))
        _ = try run.send(.start)
        _ = try run.send(.arrive(changed: empty, containsGoal: empty, permitted: true))
        let excluded = try run.send(.constraint(holds: false))
        #expect(excluded.last == .reachability)
        _ = try run.send(.observedGoals(found: .init(members: [false])))
        let probing = try run.send(.safety(broken: .init(members: [false])))
        #expect(probing.last == .temporal)
        _ = try run.send(.observedBoundary(failed: .init(members: [failed])))
        for input in [Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true),
                      .constraint(holds: true), .observedGoals(found: .init(members: [false])),
                      .safety(broken: .init(members: [false])), .identity(seen: 0, moved: false),
                      .initialsDone] {
            _ = try run.send(input)
        }
        let claims = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        #expect(claims.last == .temporalClaim(number: .init(number: 1)))
        return run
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
        _ = try run.send(.scopes(finite: .init(members: [false, true]), moves: false))
        _ = try run.send(.start)
        for failed in [false, true] {
            _ = try run.send(.arrive(changed: empty, containsGoal: empty, permitted: true))
            _ = try run.send(.constraint(holds: false))
            _ = try run.send(.observedGoals(found: .init(members: [false])))
            _ = try run.send(.safety(broken: .init(members: [false])))
            #expect(throws: ComposedRefusal.self) {
                _ = try run.send(.observedBoundary(failed: .init(members: [true, false])))
            }
            _ = try run.send(.observedBoundary(failed: .init(members: [false, failed])))
        }
        let question = try run.send(.initialsDone)
        #expect(question == [.temporalClaim(number: .init(number: 2))])
        #expect(run.currentGraph == StateGraph(count: 0, offsets: [0], targets: [], initial: []))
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

    @Test("Only the redirected occurrence is ineligible when the next VIEW hit is concrete")
    func adjacentViewHits() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: true, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        for reply in [Checker.StepInput.scopes(finite: .init(members: [true]), moves: false), .start, arrival,
                      .constraint(holds: true), .identity(seen: 0, moved: false),
                      .observedGoals(found: .init(members: [false])), .safety(broken: .init(members: [false])),
                      .initialsDone] {
            _ = try run.send(reply)
        }

        // Two physical callbacks produce identical graph endpoints. Only the first
        // actual destination was replaced by the representative.
        _ = try run.send(arrival)
        _ = try run.send(.constraint(holds: true))
        let probe = try run.send(.identity(seen: 1, moved: true))
        try #require(probe == [.probeTemporal])
        let first = try run.send(.observedBoundary(failed: .init(members: [false])))
        try #require(first == [.retained])
        _ = try run.send(arrival)
        _ = try run.send(.constraint(holds: true))
        let second = try run.send(.identity(seen: 1, moved: false))
        try #require(second == [.retained])
        #expect(run.checkedVisit == 3)
        let questions = try run.send(.expanded(stoppedWithMoves: false, stoppedWithout: false))
        try #require(questions.last == .temporalClaim(number: .init(number: 1)))
        #expect(run.exploredGraph == StateGraph(count: 1, offsets: [0, 2], targets: [1, 1], initial: [1]))

        let redirect = Trace(path: [1, 1], loop: [], edges: [1])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: redirect, boundary: 0)) }
        let physical = Trace(path: [1, 1], loop: [], edges: [2])
        let request = try run.send(.checkedPrefix(trace: physical, boundary: 0))
        let root = StateID(number: 1)
        try #require(request == [.confirm(from: root, to: root, edge: 2)])
        let result = try run.send(.stepped(taken: true))
        #expect(result.first == .temporalVerdict(claim: .init(number: 1), status: .violated, trace: physical))
    }

    @Test("Refusing a second arrival leaves the pending boundary and its original visit number intact")
    func duplicateArrival() throws {
        var run = CheckerRun(configuration: .init(budget: 2, goals: 1, invariants: 1,
            usesView: true, frozenFields: 0, shorterStops: false, stopOnViolation: false,
            stopOnReachability: false, retainGraph: true, temporalClaims: 1))
        let arrival = Checker.StepInput.arrive(changed: empty, containsGoal: empty, permitted: true)
        _ = try run.send(.scopes(finite: .init(members: [true]), moves: false))
        _ = try run.send(.start)
        _ = try run.send(arrival)
        _ = try run.send(.constraint(holds: false))
        _ = try run.send(.observedGoals(found: .init(members: [false])))
        let probe = try run.send(.safety(broken: .init(members: [false])))
        try #require(probe == [.temporal])
        #expect(run.checkedVisit == 1)
        #expect(throws: ComposedRefusal.self) { _ = try run.send(arrival) }
        #expect(run.checkedVisit == 1)
        _ = try run.send(.observedBoundary(failed: .init(members: [true])))
        _ = try run.send(.initialsDone)
        let prefix = Trace(path: [], loop: [], edges: [])
        #expect(throws: ComposedRefusal.self) { _ = try run.send(.checkedPrefix(trace: prefix, boundary: 2)) }
        let result = try run.send(.checkedPrefix(trace: prefix, boundary: 1))
        #expect(result == [.temporalVerdict(claim: .init(number: 1), status: .violated, trace: prefix),
                           .finished(outcome: .violation)])
    }
}
