import Testing
@testable import SwiftTLA

struct LivenessTraversalTests {
    @Test("A lasso prefix follows sorted first discovery and keeps the selected edge")
    func prefixUsesFirstOrderedEdge() throws {
        let checker = LivenessChecker<Int, Int, Int>(states: [0, 1, 2, 4, 5], transitions: [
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

    @Test("A leads-to witness stays below the response after its trigger")
    func leadsToDoesNotCrossResponse() throws {
        let checker = LivenessChecker<Int, Int, Int>(states: Set(0...6), transitions: [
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
}
