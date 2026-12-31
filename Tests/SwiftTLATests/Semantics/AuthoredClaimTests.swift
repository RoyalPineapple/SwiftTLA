@testable import CheckFixtures
import Testing
@testable import SwiftTLA

struct AuthoredClaimTests {
    @Test("A keyed claim must cover its exact declared domain")
    func keyedClaimDomain() throws {
        let binding = _TemporalPredicate<Int>.keyed(ids: [1, 2], word: { .eventually($0) }) { upper, _ in
            TotalMap(keys: [1, upper]) { $0 == 1 }
        }
        let leaf = try #require(binding.condition.predicates.first)
        #expect(try leaf(2, 2, reading: .observation))
        for upper in [1, 3] {
            #expect(throws: ExplorationError.temporalDomainMismatch) {
                try leaf(upper, upper, reading: .observation)
            }
        }
    }

    @Test("An invariant and a goal that share a private helper can be selected independently")
    func authoredProperties() throws {
        let two = AuthoredClaimCounter(count: 2)
        let three = AuthoredClaimCounter(count: 3)
        #expect(two.satisfies(.belowThree))
        #expect(!three.satisfies(.belowThree))

        // At three the invariant fails and the goal still holds. Each selection
        // must report only the requested kind of claim.
        #expect(try three.violatedInvariants(checking: [.ReachesTwo], atLevel: 4).isEmpty)
        #expect(try three.matchedReachabilityProperties(checking: [.ReachesTwo]) == [.ReachesTwo])
        #expect(try three.matchedReachabilityProperties(checking: [.BelowThree]).isEmpty)
    }

    @Test("The bound progress predicate reads enabledness on the supplied state")
    func authoredTemporal() throws {
        // All reachable states satisfy Progress. At one both actions are disabled
        // before completion, so a constant result or a captured receiver fails.
        let stalled = EnablednessCounter(value: 1)
        let ready = EnablednessCounter(value: 2)
        let bindings = try ready._temporalBindings(checking: [.Progress])
        let binding = try #require(bindings[.Progress])
        guard case .always(let progress) = binding.condition, case .state = progress.scope else {
            Issue.record("Progress must bind a state predicate under always")
            return
        }
        #expect(try !progress(stalled, ready, reading: .observation))
        #expect(try progress(ready, stalled, reading: .observation))
        #expect(try !stalled.satisfies(.available))
        #expect(try ready.satisfies(.available))
    }

    @Test("A generated TotalMap claim reads its member once per requested state, even in reverse ID order")
    func keyedMemberReads() throws {
        var machine = try NumberedDeli(configuredWith: .init())
        let bindings = try machine._temporalBindings(checking: [.everyoneEats])
        let claim = try #require(bindings[.everyoneEats])
        #expect(claim.ids == ["1", "2", "3"])
        let waiting = machine.snapshot
        try machine.step(.serve(guest: 1))
        try checkReadings(claim, states: [waiting, machine.snapshot], expected: [
            [false, false, false],
            [true, false, false]
        ])
    }

    @Test("A dictionary claim distinguishes a missing key from a present key whose value returns to false")
    func lingeringReadings() throws {
        var machine = try LingeringDeli(configuredWith: .init())
        let bindings = try machine._temporalBindings(checking: [.everyoneSeatedEats])
        let claim = try #require(bindings[.everyoneSeatedEats])
        #expect(claim.ids == ["ann"])
        let empty = machine.snapshot
        try machine.step(.sitAndEat)
        let eating = machine.snapshot
        try machine.step(.finish)
        try checkReadings(claim, states: [empty, eating, machine.snapshot], expected: [
            [false, false],
            [true, true],
            [true, false]
        ])
    }

    @Test("One dictionary observation supplies presence and value for every ID")
    func dictionaryMemberReads() throws {
        var machine = try AnnOnlyDeli(configuredWith: .init())
        let bindings = try machine._temporalBindings(checking: [.everyoneWhoComesInEats])
        let claim = try #require(bindings[.everyoneWhoComesInEats])
        #expect(claim.ids == ["ann", "bo"])
        let empty = machine.snapshot
        try machine.step(.comeIn(customer: .bo))
        let bo = machine.snapshot
        try machine.step(.comeIn(customer: .ann))
        let both = machine.snapshot
        try machine.step(.serve(customer: .ann))
        try checkReadings(claim, states: [empty, bo, both, machine.snapshot], expected: [
            [false, false, false, false],
            [false, false, true, false],
            [true, false, true, false],
            [true, true, true, false]
        ])
    }

    private func checkReadings<State: Sendable>(_ claim: _TemporalBinding<State>, states: [State],
                                                expected: [[Bool]]) throws {
        try #require(states.count == expected.count)
        let reads = Locked<[Int]>([])
        let leaves = claim.condition.predicates.map { leaf -> _TemporalPredicate<Int> in
            leaf.project { start, end in
                reads.withLock { $0.append(start) }
                return (states[start], states[end])
            }
        }
        var readings = TemporalReadings()
        for row in states.indices {
            let answers = try leaves.reversed().map {
                try readings.answer($0, at: row + 1, row, row, reading: .observation)
            }
            #expect(Array(answers.reversed()) == expected[row])
            #expect(reads.withLock { $0 } == Array(0...row))
        }
    }

    @Test("A projected member keeps the idle demand of its temporal declaration", arguments: [false, true])
    func memberIdleObservation(_ observesIdle: Bool) throws {
        let condition = _TemporalPredicate<Int>.bind(.eventually(.state), needsReadiness: observesIdle) { value, _, _ in
            .eventually(value == 1)
        }
        let leaf = try #require(condition.predicates.first)
        let projected: _TemporalPredicate<[Int]> = leaf.project { ($0[1], $1[1]) }
        #expect(projected.needsReadiness == observesIdle)
        #expect(try projected([0, 1], [0, 1], reading: .observation))
        #expect(try !projected([1, 0], [1, 0], reading: .observation))
    }

    @Test("Safety and the selected fair scope share one native getter reading per admitted state")
    func getterCounts() throws {
        let calls = Locked<[Int]>([])
        struct Counter: Sendable {
            let value: Int
            let calls: Locked<[Int]>
            var progress: TemporalProperty {
                calls.withLock { $0.append(value) }
                return .all([.always(value >= 0), .conditional(value == 0,
                    then: .leadsTo(value == 0, value == 1), else: .eventually(false))])
            }
        }
        let formula = _TemporalPredicate<Int>.bind(.all([
            .always(.state), .conditional(.state, then: .leadsTo(.state, .state), else: .eventually(.state))
        ])) { state, _, _ in Counter(value: state, calls: calls).progress }
        let finite = FiniteSafety(bound: formula)
        var receipt = FiniteSafetyReceipt()
        #expect(calls.withLock { $0.isEmpty })
        for state in 0...1 {
            let failure = try finite.firstFailure(from: state == 0 ? nil : 0, to: state, reading: .observation) {
                receipt.readings.admit($0, state: state + 1, move: state == 0 ? nil : 1)
            }
            #expect(failure == nil)
        }
        let graph = TemporalGraphAdapter<Int, Int, Int>(states: [0, 1],
            transitions: [0: [.init(source: 0, action: 1, target: 1)]],
            fairness: [(scope: 1, isStrong: false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let answer = try graph.evaluate(bound: formula, initialStates: [0], checkSafetyPrefixes: true,
            finiteSafety: receipt, renderScope: { String($0) })
        #expect(answer.report.status == .satisfied)
        #expect(calls.withLock { $0 } == [0, 1])
    }

    @Test("One move observation constructs both arguments but skips unchanged selections")
    func selectedMoves() throws {
        let entries = Locked(0)
        let relations = Locked(0)
        struct Pair {
            let value: Int
            let entries: Locked<Int>
            let relations: Locked<Int>
            func property(next: Int) -> TemporalProperty {
                entries.withLock { $0 += 1 }
                return .all([._alwaysStep(on: value, next: next) { old, new in
                    relations.withLock { $0 += 1 }
                    return new > old
                }, ._alwaysStep(on: value % 2 == 0, next: next % 2 == 0) { _, _ in
                    relations.withLock { $0 += 1 }
                    return false
                }])
            }
        }
        let formula = _TemporalPredicate<Int>.bind(.all([.always(.move), .always(.move)])) { start, end, _ in
            Pair(value: start, entries: entries, relations: relations).property(next: end)
        }
        let finite = FiniteSafety(bound: formula)
        #expect(try finite.firstFailure(from: nil, to: 0, reading: .observation) == nil)
        #expect(entries.withLock { $0 } == 0)
        #expect(try finite.firstFailure(from: 0, to: 2, reading: .observation) == nil)
        #expect(entries.withLock { $0 } == 1)
        #expect(relations.withLock { $0 } == 1)
        let failure = try finite.firstFailure(from: 2, to: 1, reading: .observation)
        #expect(failure?.leaf == 0)
        #expect(failure?.move == true)
        #expect(entries.withLock { $0 } == 2)
        #expect(relations.withLock { $0 } == 3)
    }

    @Test("An invariant that calls a private helper holds, then fails after three bumps")
    func helperInvariant() throws {
        var machine = try AuthoredClaimCounter(configuredWith: .init())
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try machine.matchedReachabilityProperties().isEmpty)
        try machine.step(.bump)
        try machine.step(.bump)
        #expect(try machine.violatedInvariants(atLevel: 3).isEmpty)
        #expect(try machine.matchedReachabilityProperties() == [.ReachesTwo])
        try machine.step(.bump)
        #expect(try machine.violatedInvariants(atLevel: 4) == [.BelowThree])

        let result = try ReachabilityGraph.check(initialMachines: [AuthoredClaimCounter(configuredWith: .init())], maximumStates: 10,
            checking: .init(properties: [.BelowThree], checkDeadlock: false))
        guard case .counterexample(let counterexample) = result else {
            Issue.record("BelowThree must fail at three; found \(result)")
            return
        }
        #expect(counterexample.violations == [.invariant(.BelowThree)])
        #expect(counterexample.trace.map { $0.action } == [nil, .bump, .bump, .bump])
        #expect(counterexample.trace.map { $0.state.count } == [0, 1, 2, 3])
    }

    @Test("A claim reads where the process stands")
    func positionInClaims() throws {
        var machine = try AuthoredClaimProcess(configuredWith: .init())
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        for _ in 0..<3 { try machine.step(.tick) }
        #expect(try machine.violatedInvariants(atLevel: 4) == [.NeverFinished])
        #expect(try machine.matchedReachabilityProperties() == [.Finished])

        let result = try ReachabilityGraph.check(initialMachines: [AuthoredClaimProcess(configuredWith: .init())], maximumStates: 10,
            checking: .init(properties: [.NeverFinished], checkDeadlock: false))
        guard case .counterexample(let counterexample) = result else {
            Issue.record("NeverFinished must fail once the process finishes; found \(result)")
            return
        }
        #expect(counterexample.trace.map { $0.action } == [nil, .tick, .tick, .tick])
    }
}
