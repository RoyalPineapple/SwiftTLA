@testable import SwiftTLA
import Testing

/// The counterexample search passes over a cycle root whose prefix would already be longer than the best
/// counterexample's, because counterexamples rank by prefix length first. If it passed over a root it needed, the
/// counterexample would come back with a longer prefix than the shortest one, or not at all. These tests compute that
/// shortest prefix independently, with a breadth-first search over the edge rows, and require the counterexample to
/// have it, on every graph of three states and a fixed sample of graphs of four.
struct LivenessRootSkipTests {
    private struct Graph {
        let count: Int
        let rows: [[Int]]

        /// Bit `source * count + target` of `edges` is an edge.
        init(count: Int, edges: Int) {
            self.count = count
            rows = (0..<count).map { source in (0..<count).filter { edges >> (source * count + $0) & 1 == 1 } }
        }

        /// Action 1 on an edge to a later state, action 2 on an edge back or to itself.
        func checker(fairness: [(scope: Int, isStrong: Bool)]) -> TemporalGraphAdapter<Int, Int, Int> {
            let transitions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { source, targets in
                (source, targets.map { GraphEdge(source: source, action: $0 > source ? 1 : 2, target: $0) })
            })
            return TemporalGraphAdapter(states: Set(0..<count), transitions: transitions, fairness: fairness,
                matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        }

        /// The fewest states on a path from one of `initial` to each state, through `allowed` only.
        func pathLengths(from initial: [Int], within allowed: Set<Int>) -> [Int: Int] {
            var lengths: [Int: Int] = [:]
            var frontier = initial.filter(allowed.contains)
            var length = 1
            while !frontier.isEmpty {
                var next: [Int] = []
                for state in frontier where lengths[state] == nil {
                    lengths[state] = length
                    next += rows[state].filter { allowed.contains($0) && lengths[$0] == nil }
                }
                frontier = next
                length += 1
            }
            return lengths
        }
    }

    private static let fairnessChoices: [[(scope: Int, isStrong: Bool)]] = [
        [], [(1, false)], [(1, true)], [(1, false), (2, true)], [(2, false)],
    ]

    /// Checks `<>goal`, `[]<>goal` and `<>[]goal` on one graph. Returns how many came back violated.
    private static func check(_ graph: Graph, goal: Int, initial: [Int], fairness: [(scope: Int, isStrong: Bool)]) throws
        -> Int {
        let checker = graph.checker(fairness: fairness)
        let all = Set(0..<graph.count)
        let negative = all.filter { goal >> $0 & 1 == 0 }
        let isGoal: @Sendable (Int, Int) throws -> Bool = { state, _ in goal >> state & 1 == 1 }
        // The states a counterexample's prefix may pass through, and the components its cycle may go around.
        let shapes: [(TemporalCondition<@Sendable (Int, Int) throws -> Bool>, prefix: Set<Int>, eligible: (Set<Int>) -> Bool)] = [
            (.eventually(isGoal), negative, { _ in true }),
            (.alwaysEventually(isGoal), all, { _ in true }),
            (.eventuallyAlways(isGoal), all, { !$0.isDisjoint(with: negative) }),
        ]
        var violated = 0
        for (property, prefixStates, eligible) in shapes {
            let analysis = try checker.analyze(property, initialStates: initial) { "\($0)" }
            let lengths = graph.pathLengths(from: initial, within: prefixStates)
            let shortest = analysis.fairComponents.filter(eligible).flatMap { $0 }.compactMap { lengths[$0] }.min()
            let label = "rows \(graph.rows) goal \(goal) initial \(initial) fairness \(fairness) \(property)"
            #expect(analysis.witness?.prefix.count == shortest, "\(label)")
            if analysis.witness?.prefix.count != shortest { throw CancellationError() }
            if analysis.witness != nil { violated += 1 }
        }
        return violated
    }

    @Test("The counterexample has the shortest possible prefix on every three-state graph")
    func everyThreeStateGraph() throws {
        var violated = 0
        for edges in 0..<512 {
            for goal in 0..<8 {
                for initial in [[0], [0, 2]] {
                    for fairness in Self.fairnessChoices {
                        violated += try Self.check(Graph(count: 3, edges: edges), goal: goal, initial: initial, fairness: fairness)
                    }
                }
            }
        }
        #expect(violated > 1_000)
    }

    @Test("The counterexample has the shortest possible prefix on four-state graphs")
    func fourStateGraphs() throws {
        // A fixed sample of the 65,536 graphs on four states, which have more ties in prefix length.
        var seed: UInt64 = 0x5EED
        for _ in 0..<1_000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            for fairness in Self.fairnessChoices {
                _ = try Self.check(Graph(count: 4, edges: Int(seed >> 48)), goal: Int(seed >> 20) & 15, initial: [0],
                    fairness: fairness)
            }
        }
    }
}
