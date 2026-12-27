@testable import SwiftTLA
import Testing

struct TemporalWitnessOrderTests {
    /// A zero-prefix four-edge cycle and a one-edge prefix with a two-edge cycle both refute
    /// eventual arrival at 7. A shortest *total* walk would follow action 5 instead.
    @Test func shorterPrefixWinsEvenWhenItCostsMoreMoves() throws {
        let edges = [(1, 1, 2), (2, 2, 3), (3, 3, 4), (4, 4, 1), (1, 5, 5), (5, 6, 6), (6, 7, 5)]
        let rows = Dictionary(grouping: edges.map { GraphEdge(source: $0.0, action: $0.1, target: $0.2) },
                              by: \.source)
        let judge = TemporalJudgeDifferentialGraph.Judge(
            states: Set(1...6), transitions: rows, fairness: [(1, false)], matches: { _, _ in true },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let answer = try judge.analyze(.eventually { state, _ in state == 7 }, initialStates: [1], renderScope: String.init)
        #expect(answer.status == .violated)
        #expect(answer.reason == .violatingFairLasso)
        let witness = try #require(answer.witness)
        #expect(witness.prefix == [1])
        #expect(witness.prefixActions.isEmpty)
        #expect(witness.cycle == [1, 2, 3, 4, 1])
        #expect(witness.cycleActions == [1, 2, 3, 4])
        try #require(witness.cycle.count == witness.cycleActions.count + 1)
        for (index, action) in witness.cycleActions.enumerated() {
            let from = witness.cycle[index]
            let to = witness.cycle[index + 1]
            #expect(rows[from]?.contains { $0.action == action && $0.target == to } == true)
        }
    }
}
