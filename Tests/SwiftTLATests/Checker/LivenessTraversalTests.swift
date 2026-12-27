import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct LivenessTraversalTests {
    @Test("An equal-length path to one lasso root keeps the first discovery")
    func diamondKeepsFirstArrivalAtOneRoot() throws {
        // The action order reaches 3 before 2. State ranking never gets a second prefix for root 4.
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: [1, 2, 3, 4], transitions: [
            1: [.init(source: 1, action: 1, target: 3), .init(source: 1, action: 2, target: 2)],
            2: [.init(source: 2, action: 3, target: 4)],
            3: [.init(source: 3, action: 4, target: 4)],
            4: [],
        ], fairness: [], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })

        let result = try checker.analyze(.eventuallyAlways { state, _ in state != 4 },
            initialStates: [1], renderScope: String.init)
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        let witness = try #require(result.witness)
        #expect(witness.prefix == [1, 3, 4])
        #expect(witness.prefixActions == [1, 4])
        #expect(witness.cycle == [4, 4])
        #expect(witness.cycleActions == [nil])
    }
    @Test("A lasso prefix follows sorted first discovery and keeps the selected edge")
    func prefixUsesFirstOrderedEdge() throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: [0, 1, 2, 4, 5], transitions: [
            0: [.init(source: 0, action: 90, target: 1), .init(source: 0, action: 0, target: 2)],
            1: [.init(source: 1, action: 10, target: 4)],
            2: [.init(source: 2, action: 22, target: 4), .init(source: 2, action: 21, target: 4)],
            4: [.init(source: 4, action: 30, target: 5)],
        ], fairness: [], matches: { $0 == $1 },
            actionOrder: { $0 / 10 < $1 / 10 }, stateOrder: { $0 < $1 })

        let result = try checker.analyze(.always { $0 != 4 || $1 != 5 }, initialStates: [0], renderScope: String.init)
        let witness = try #require(result.witness)
        #expect(witness.prefix == [0, 2, 4, 5])
        #expect(witness.prefixActions == [0, 22, 30])
        #expect(witness.cycle == [5, 5])
        #expect(witness.cycleActions == [nil])
    }

    @Test("Comparator-equivalent but distinct state witnesses keep component order instead of breaking ties by actions")
    func equivalentStatesKeepComponentOrder() throws {
        let states: Set<Int> = [1, 2]
        let transitions: [Int: [GraphEdge<Int, Int>]] = [
            1: [.init(source: 1, action: 1, target: 1)],
            2: [.init(source: 2, action: 2, target: 2)]
        ]
        for reverse in [false, true] {
            let checker = TemporalGraphAdapter<Int, Int, Int>(states: states, transitions: transitions,
                fairness: [(0, false)], matches: { _, _ in true }, changes: { _, _, _ in true },
                actionOrder: { reverse ? $0 > $1 : $0 < $1 }, stateOrder: { _, _ in false })
            let result = try checker.analyze(.alwaysEventually { _, _ in false }, initialStates: [1, 2], renderScope: String.init)
            let witness = try #require(result.witness)
            let first = try #require(result.fairComponents.first?.first)
            #expect(witness.prefix == [first])
            #expect(witness.cycle == [first, first])
            #expect(witness.cycleActions == [first])
        }
    }

    @Test("A leads-to witness stays below the response after its trigger")
    func leadsToDoesNotCrossResponse() throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: Set(0...6), transitions: [
            0: [.init(source: 0, action: 0, target: 1)],
            1: [.init(source: 1, action: 42, target: 2), .init(source: 1, action: 42, target: 3)],
            2: [.init(source: 2, action: 0, target: 5), .init(source: 2, action: 0, target: 6)],
            3: [.init(source: 3, action: 42, target: 4)],
            4: [.init(source: 4, action: 42, target: 5)],
        ], fairness: [(42, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })

        let result = try checker.analyze(.leadsTo({ state, _ in state == 1 }, { state, _ in state == 2 }),
            initialStates: [0], renderScope: String.init)
        let witness = try #require(result.witness)
        #expect(result.fairComponents == [Set([5])])
        #expect(witness.prefix == [0, 1, 3, 4, 5])
        #expect(witness.prefixActions == [0, 42, 42, 42])
        #expect(witness.cycle == [5, 5])
    }

    @Test("Many leads-to triggers retain ordered witnesses in the response-free graph")
    func manyTriggerWitness() throws {
        let initial = 0
        let response = 1
        let triggers = 2..<66
        let left = 66
        let right = 67
        let firstSink = 68
        let secondSink = 69
        let beyondResponse = 70
        let detour = 71
        let firstDirectTrigger = triggers.upperBound - 4

        func edge(_ source: Int, _ action: Int, _ target: Int) -> GraphEdge<Int, Int> {
            .init(source: source, action: action, target: target)
        }
        var transitions = [
            initial: triggers.reversed().map { edge(initial, 0, $0) },
            response: [edge(response, 0, firstSink), edge(response, 0, beyondResponse)],
            left: [edge(left, 1, firstSink), edge(left, 1, secondSink)],
            right: [edge(right, 1, secondSink), edge(right, 1, firstSink)],
            firstSink: [edge(firstSink, 50, firstSink), edge(firstSink, 40, firstSink)],
            detour: [edge(detour, 1, right)],
        ]
        for trigger in triggers {
            transitions[trigger] = trigger < firstDirectTrigger
                ? [edge(trigger, 20, detour), edge(trigger, 1, response)]
                : [edge(trigger, 30, left), edge(trigger, 22, right), edge(trigger, 21, right), edge(trigger, 1, response)]
        }
        let checker = TemporalGraphAdapter<Int, Int, Int>(states: Set(initial...detour), transitions: transitions,
            fairness: [(1, false)], matches: { $0 == $1 },
            actionOrder: { $0 / 10 < $1 / 10 }, stateOrder: { $0 < $1 })
        let isTrigger: @Sendable (Int, Int) -> Bool = { state, _ in triggers.contains(state) }

        // The start may satisfy the response. After the trigger, the cheaper first edge to
        // the response cannot be used. The two retained edges to right tie in the edge order.
        let failing = try checker.analyze(.leadsTo(isTrigger, { state, _ in state == initial || state == response }),
            initialStates: [initial], renderScope: String.init)
        #expect(failing.status == .violated)
        #expect(Set(failing.fairComponents) == [Set([firstSink]), Set([secondSink])])
        #expect(Set(failing.rejectedComponents) == Set((Array(triggers) + [left, right, detour]).map { Set([$0]) }))
        let witness = try #require(failing.witness)
        // The 60 earlier sources have longer prefixes. The winning source comes after the cache fills.
        #expect(witness.prefix == [initial, firstDirectTrigger, right, firstSink])
        #expect(witness.prefixActions == [0, 22, 1])
        #expect(witness.cycle == [firstSink, firstSink])
        #expect(witness.cycleActions == [40])

        // Rechecking with a different response removes both continuations out of every trigger.
        let holding = try checker.analyze(.leadsTo(isTrigger, { state, _ in
            state == initial || state == response || state == left || state == right || state == detour
        }), initialStates: [initial], renderScope: String.init)
        #expect(holding.status == .satisfied)
        #expect(holding.witness == nil)
        #expect(holding.fairComponents.isEmpty)
    }
}
