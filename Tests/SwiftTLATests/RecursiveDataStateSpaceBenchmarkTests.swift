import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// Whether the benchmark runs. It is a measurement for the coordinator, not a check: run it with
/// `SWIFTTLA_RECURSIVE_DATA_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter RecursiveDataStateSpaceBenchmarkTests`.
private var benchmarkRequested: Bool { ProcessInfo.processInfo.environment["SWIFTTLA_RECURSIVE_DATA_BENCHMARK"] != nil }

/// The binary search trees over the subsets of `keys` keys: the sum over k of C(keys, k) times the k-th Catalan
/// number, in plain Swift arithmetic.
private func searchTreeCount(keys: Int) -> Int {
    var catalan = [1]
    for n in 1...max(keys, 1) {
        catalan.append((0..<n).reduce(0) { $0 + catalan[$1] * catalan[n - 1 - $1] })
    }
    var binomial = 1
    var total = 0
    for k in 0...keys {
        total += binomial * catalan[k]
        binomial = binomial * (keys - k) / (k + 1)
    }
    return total
}

/// State-space growth against tree size: `SearchTreeGrowth` explored for 1 through 7 keys, with its time.
@Suite("Recursive data state space against tree size")
struct RecursiveDataStateSpaceBenchmarkTests {
    @Test("the explored trees match the count of search trees; print states and time for each size",
          .enabled(if: benchmarkRequested), arguments: Array(1...7))
    func statesAgainstKeys(keys: Int) throws {
        let scenario = SearchTreeGrowth.Machine.ValidationScenario.run("growth", configuration: try .init(keys: keys),
            checking: [])
        let start = ContinuousClock.now
        let graph = try scenario.explore(maximumStates: 1_000_000)
        let elapsed = ContinuousClock.now - start
        #expect(graph.transitions.count == searchTreeCount(keys: keys))
        print("recursive-data-benchmark keys=\(keys) states=\(graph.transitions.count) time=\(elapsed)")
    }
}
