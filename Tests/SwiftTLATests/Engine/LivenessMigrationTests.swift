@testable import SwiftTLA
import Testing

struct LivenessMigrationTests {
    private typealias Checker = TemporalGraphAdapter<Int, Int, Int>

    @Test("A retry records its rejected parent before its weakly unfair child")
    func retryOrder() throws {
        let checker = Checker(states: [1, 2, 3, 4], transitions: [
            1: [.init(source: 1, action: 9, target: 4), .init(source: 1, action: 4, target: 3),
                .init(source: 1, action: 3, target: 2)],
            2: [.init(source: 2, action: 1, target: 1), .init(source: 2, action: 8, target: 4)],
            3: [.init(source: 3, action: 1, target: 1)]
        ], fairness: [(9, true), (8, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let result = try checker.analyze(.alwaysEventually { state, _ in state == 4 },
            initialStates: [1], renderScope: { String($0) })
        #expect(result.rejectedComponents == [[1, 2, 3], [2]])
        #expect(result.fairComponents == [[3]])
        #expect(result.witness?.prefix == [1, 3])
        #expect(result.witness?.cycleActions == [nil])
    }

    @Test("The first fair group loses to an equal-length witness with earlier states and exact parallel actions")
    func ranksParallelEdges() throws {
        let checker = Checker(states: [1, 2, 3], transitions: [
            1: [.init(source: 1, action: 9, target: 2), .init(source: 1, action: 1, target: 3),
                .init(source: 1, action: 5, target: 2)],
            2: [.init(source: 2, action: 8, target: 2), .init(source: 2, action: 2, target: 2),
                .init(source: 2, action: 7, target: 2)],
            3: [.init(source: 3, action: 8, target: 3)]
        ], fairness: [(1, false), (7, false)], matches: { action, scope in
            action == scope || (scope == 7 && action == 8)
        }, changes: { _, _, _ in true }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let result = try checker.analyze(.eventuallyAlways { _, _ in false },
            initialStates: [1], renderScope: { String($0) })
        #expect(result.fairComponents == [[3], [2]])
        #expect(result.rejectedComponents == [[1]])
        let witness = try #require(result.witness)
        #expect(witness.prefix == [1, 2])
        #expect(witness.prefixActions == [5])
        #expect(witness.cycle == [2, 2])
        #expect(witness.cycleActions == [7])
    }

    @Test("An abstract promise excludes its own edges from the cycle while the prefix remains free")
    func abstractFairness() throws {
        let checker = Checker(states: [1, 2], transitions: [
            1: [.init(source: 1, action: 2, target: 2)],
            2: [.init(source: 2, action: 1, target: 1)]
        ], fairness: [(1, false)], matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let trace = try checker.fairnessViolation(initialStates: [1], isStrong: true,
            enabledStates: [2], takesAction: { source, target in source == 2 && target == 1 })
        #expect(trace == nil)
    }
}
