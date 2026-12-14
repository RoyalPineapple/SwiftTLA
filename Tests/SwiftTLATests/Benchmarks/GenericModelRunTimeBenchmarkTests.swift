import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// Whether the benchmark runs. It is a measurement for the coordinator, not a check: run it with
/// `SWIFTTLA_GENERIC_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter GenericModelRunTimeBenchmarkTests`.
private var benchmarkRequested: Bool { ProcessInfo.processInfo.environment["SWIFTTLA_GENERIC_BENCHMARK"] != nil }

/// A seeded random graph of `count` nodes numbered from one, each with up to `degree` successors.
private func randomGraph(count: Int, degree: Int, seed: UInt64) -> [[Int]] {
    var generator = SeededGenerator(state: seed)
    return (1...count).map { _ in
        (0..<Int.random(in: 0...degree, using: &generator)).map { _ in Int.random(in: 1...count, using: &generator) }
    }
}

/// How long `body` takes, the fastest of `rounds` runs.
private func fastest(rounds: Int, _ body: () throws -> Void) rethrows -> Duration {
    var best = Duration.seconds(Int64.max)
    for _ in 0..<rounds {
        let start = ContinuousClock.now
        try body()
        best = min(best, ContinuousClock.now - start)
    }
    return best
}

/// The run time of one generic model with `Int` keys (a `Set` and a `Dictionary`) against the same
/// algorithm over numbered arrays. Both are generated machines run to completion on the same graph.
@Suite("Generic model run time against numbered arrays")
struct GenericModelRunTimeBenchmarkTests {
    @Test("a keyed closure over Int keys and a numbered closure reach the same nodes; print their run times",
          .enabled(if: benchmarkRequested), arguments: [1_000, 10_000, 100_000])
    func keyedAgainstNumbered(count: Int) throws {
        let graph = randomGraph(count: count, degree: 4, seed: 0x6E6E_5EED)
        let seeds = [1, count / 2 + 1]

        let numbered = NumberedClosure.Configuration(count: count,
            offsets: graph.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
            targets: Array(graph.joined()), seeds: seeds)
        let keyed = KeyedClosure<Int>.Configuration(
            successors: Dictionary(uniqueKeysWithValues: graph.enumerated().map { ($0.offset + 1, $0.element) }),
            seeds: seeds)
        let bound = 2 * seeds.count + 2 * numbered.targets.count + 4 * count + 6

        var numberedReached = 0
        let numberedTime = try fastest(rounds: 5) {
            var machine = try NumberedClosure.Machine.makeMachine(configuration: numbered)
            _ = try machine.runToCompletion(maximumSteps: bound)
            numberedReached = machine.state.queue.count
        }
        var keyedReached = 0
        let keyedTime = try fastest(rounds: 5) {
            var machine = try KeyedClosure<Int>.Machine.makeMachine(configuration: keyed)
            _ = try machine.runToCompletion(maximumSteps: bound)
            keyedReached = machine.state.queue.count
        }

        #expect(keyedReached == numberedReached)
        let factor = keyedTime / numberedTime
        print("generic-model-benchmark nodes=\(count) edges=\(numbered.targets.count) reached=\(numberedReached)"
            + " numbered=\(numberedTime) keyed=\(keyedTime) factor=\(String(format: "%.2f", factor))")
    }
}
