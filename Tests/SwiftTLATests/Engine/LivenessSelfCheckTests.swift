@_spi(Checking) import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The graph both searches get for one input: only edges between states that are not goals, in state order.
private func configuration(edges: Int, goal: Int) -> LivenessSelfCheck.Interleaving.Configuration {
    func bit(_ mask: Int, _ index: Int) -> Bool { mask >> index & 1 == 1 }
    let rows = (1...3).map { source in
        (1...3).filter { target in
            bit(edges, (source - 1) * 3 + target - 1) && !bit(goal, source - 1) && !bit(goal, target - 1)
        }
    }
    let targets = Array(rows.joined())
    return .init(edges: edges, goal: goal, offsets: [0, rows[0].count, rows[0].count + rows[1].count, targets.count],
                 targets: targets, initial: bit(goal, 0) ? [] : [1], takes: targets.map { _ in true },
                 moves: (0..<3).map { row in (0..<3).contains { bit(edges, row * 3 + $0) } })
}

struct LivenessSelfCheckTests {
    @Test("Liveness and shortest trace agree with every path on every three-state graph and goal",
          arguments: 0..<16)
    func everyThreeStateGraph(partition: Int) throws {
        typealias Check = LivenessSelfCheck.Interleaving
        let started = ContinuousClock.now
        let first = 32 * partition
        var rows: [String] = []
        var misses = 0
        for edges in first..<(first + 32) {
            for goal in 0..<8 {
                let report = try Check.makeMachine(configuration: configuration(edges: edges, goal: goal)).checkReport(
                    properties: Set(Check.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
                guard case .exhausted(let reached) = report.outcome else {
                    Issue.record("edges \(edges) goal \(goal): \(report)")
                    return
                }
                #expect(reached.temporalResults[.answers]?.status == .satisfied, "edges \(edges) goal \(goal)")
                let missed = LivenessSelfCheck(edges: edges, goal: goal, offsets: [], targets: [], initial: [],
                                               takes: [], moves: []).goalCanBeMissed
                if missed { misses += 1 }
                rows.append("\(edges * 8 + goal):\(reached.stateCount):\(missed ? 1 : 0)")
            }
        }
        try #require(rows.count == 256)
        #expect(misses > 0 && misses < rows.count)
        print("Liveness rows \(partition) \(rows.joined(separator: ","))")
        print("Liveness partition \(partition) finished in \(ContinuousClock.now - started)")
    }
}
