import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

private var livenessBenchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_LIVENESS_BENCHMARK"] == "1"
}

struct LivenessTraversalBenchmarkTests {
    @Test("500k states with ordered lasso reconstruction and a whole-graph reachability pass",
          .enabled(if: livenessBenchmarkRequested))
    func largeTransitionWitness() throws {
        let count = 500_000
        let sink = count - 1
        let states = Set(0..<count)
        var generator = SeededGenerator(state: 0xC405)
        var transitions: [Int: [GraphEdge<Int, Int>]] = [:]
        transitions.reserveCapacity(count)
        for state in 0..<sink {
            let first = Int(generator.next() % UInt64(sink - 2)) + 2
            let second = Int(generator.next() % UInt64(sink - 2)) + 2
            transitions[state] = [
                .init(source: state, action: 3, target: first),
                .init(source: state, action: 2, target: (state + 1) % sink),
                .init(source: state, action: 0, target: state == 1 ? sink : second),
            ]
        }
        transitions[sink] = (0...2).map { .init(source: sink, action: $0, target: sink) }

        for _ in 0..<3 {
            let start = ContinuousClock.now
            let checker = TemporalGraphAdapter<Int, Int, Int>(states: states, transitions: transitions,
                fairness: [], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
            let result = try checker.analyze(.always { $0 != 1 || $1 != sink }, initialStates: [0], renderScope: String.init)
            let elapsed = ContinuousClock.now - start
            let witness = try #require(result.witness)
            #expect(witness.prefix == [0, 1, sink])
            #expect(witness.prefixActions == [2, 0])
            #expect(witness.cycle == [sink, sink])
            #expect(witness.cycleActions == [0])
            #expect(result.fairComponents.map(\.count) == [1, sink])
            print("liveness-traversal-benchmark states=\(count) edges=\(count * 3) time=\(elapsed)")
        }
    }
}
