@testable import SwiftTLA
import Testing

struct TemporalOrderTests {
    /// Each pair consists of legal counterexamples in WitnessOrder.tla, in discovery order.
    @Test func nativeOrder() {
        let near = Trace(path: [1, 5], loop: [6, 5], edges: [5, 6, 7])
        let long = Trace(path: [1], loop: [2, 3, 4, 1], edges: [1, 2, 3, 4])
        func pair(_ root: Int, _ action: Int, _ other: Int) -> Trace {
            Trace(path: [root], loop: [other, root], edges: [action, 6])
        }
        let first = pair(1, 5, 2)
        let second = pair(1, 1, 2)
        let third = pair(1, 1, 3)
        let cases: [(Trace, Trace, Bool)] = [
            (near, long, true), (long, first, true), (third, first, true), (first, second, true),
            (first, third, false), (first, second, false),
            (Trace(path: [1], loop: [1], edges: [0]), Trace(path: [1], loop: [1], edges: [1]), true),
            (first, first, false), (pair(2, 1, 4), pair(1, 5, 3), true)
        ]
        for (index, row) in cases.enumerated() {
            let states = index == 4 ? Array(repeating: 1, count: 6) : Array(1...6)
            let actions = [8] + (index == 5 ? Array(repeating: 1, count: 7) : Array(1...7))
            let replace = TemporalOrder.prefers(row.1, over: row.0, states: states, actions: actions)
            #expect(replace == row.2, "WitnessOrder case \(index + 1)")
        }
    }
}
