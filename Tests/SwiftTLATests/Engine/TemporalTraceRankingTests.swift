@testable import SwiftTLA
import Testing

struct TemporalTraceRankingTests {
    @Test("The first minimum survives each new candidate, including parallel moves with tied ranks")
    func firstMinimumAtEveryPrefix() {
        var generator = SeededGenerator(state: 0x5170_71)
        for _ in 0..<120 {
            let count = Int.random(in: 1...12, using: &generator)
            let actions = (0...count).map { _ in Int.random(in: 0...3, using: &generator) }
            let candidates = (1...count).map { edge in
                let length = Int.random(in: 1...4, using: &generator)
                let path = (0..<length).map { _ in Int.random(in: 1...3, using: &generator) }
                let loop = Array(repeating: path[length - 1], count: Int.random(in: 1...3, using: &generator))
                return Trace(path: path, loop: loop, edges: Array(repeating: edge, count: length + loop.count - 1))
            }
            var selected = Trace(path: [], loop: [], edges: [])
            var minimum: [Int] = []
            var winner = selected
            for candidate in candidates {
                if TemporalOrder.prefers(candidate, over: selected, states: [1, 2, 3], actions: actions) {
                    selected = candidate
                }
                let key = [candidate.path.count, candidate.loop.count] + candidate.path + candidate.loop
                    + candidate.edges.map { actions[$0] }
                if minimum.isEmpty || key.lexicographicallyPrecedes(minimum) {
                    minimum = key
                    winner = candidate
                }
                #expect(selected == winner)
            }
        }
    }
}
