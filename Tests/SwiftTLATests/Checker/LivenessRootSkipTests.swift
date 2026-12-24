@testable import SwiftTLA
import Testing

/// The counterexample search passes over cycle roots whose shortest prefix is already longer than the best
/// counterexample's. These tests run every analysis twice, with and without the skip, and require the same result:
/// verdict, reason and counterexample, ties in prefix length included.
struct LivenessRootSkipTests {
    private typealias Checker = LivenessChecker<Int, Int, Int>

    /// Every graph on `count` states whose edge bits are `edges`, with action 1 on an edge to a later state and
    /// action 2 on an edge back or to itself.
    private static func checker(count: Int, edges: Int, fairness: [(scope: Int, isStrong: Bool)]) -> Checker {
        let transitions = Dictionary(uniqueKeysWithValues: (0..<count).map { source in
            (source, (0..<count).filter { target in edges >> (source * count + target) & 1 == 1 }
                .map { GraphEdge(source: source, action: $0 > source ? 1 : 2, target: $0) })
        })
        return Checker(states: Set(0..<count), transitions: transitions, fairness: fairness, matches: { $0 == $1 },
            actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
    }

    private static let fairnessChoices: [[(scope: Int, isStrong: Bool)]] = [
        [], [(1, false)], [(1, true)], [(1, false), (2, true)], [(2, false)],
    ]

    private static func properties(goal: Int) -> [TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        let isGoal: @Sendable (Int, Int) throws -> Bool = { state, _ in goal >> state & 1 == 1 }
        let isStart: @Sendable (Int, Int) throws -> Bool = { state, _ in state == 0 }
        return [.alwaysEventually(isGoal), .eventually(isGoal), .eventuallyAlways(isGoal), .leadsTo(isStart, isGoal)]
    }

    private static func compare(count: Int, edges: Int, goal: Int, initial: [Int],
                                fairness: [(scope: Int, isStrong: Bool)]) throws -> (violated: Bool, same: Bool) {
        var skipping = checker(count: count, edges: edges, fairness: fairness)
        var asking = skipping
        skipping.skipsRootsThatCannotWin = true
        asking.skipsRootsThatCannotWin = false
        var violated = false
        for property in properties(goal: goal) {
            let skipped = try skipping.analyze(property, initialStates: initial) { "\($0)" }
            let asked = try asking.analyze(property, initialStates: initial) { "\($0)" }
            guard skipped == asked else { return (violated, false) }
            violated = violated || asked.witness != nil
        }
        return (violated, true)
    }

    @Test("Skipping roots keeps every verdict and counterexample on every three-state graph")
    func everyThreeStateGraph() throws {
        var witnesses = 0
        for edges in 0..<512 {
            for goal in 0..<8 {
                for initial in [[0], [0, 2]] {
                    for fairness in Self.fairnessChoices {
                        let result = try Self.compare(count: 3, edges: edges, goal: goal, initial: initial, fairness: fairness)
                        #expect(result.same, "edges \(edges) goal \(goal) initial \(initial) fairness \(fairness)")
                        if !result.same { return }
                        if result.violated { witnesses += 1 }
                    }
                }
            }
        }
        #expect(witnesses > 1_000)
    }

    @Test("Skipping roots keeps every verdict and counterexample on four-state graphs")
    func fourStateGraphs() throws {
        // A fixed sample of the 65,536 graphs on four states, which have more ties in prefix length.
        var seed: UInt64 = 0x5EED
        for _ in 0..<3_000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let edges = Int(seed >> 48)
            let goal = Int(seed >> 20) & 15
            for fairness in Self.fairnessChoices {
                let result = try Self.compare(count: 4, edges: edges, goal: goal, initial: [0], fairness: fairness)
                #expect(result.same, "edges \(edges) goal \(goal) fairness \(fairness)")
                if !result.same { return }
            }
        }
    }
}
