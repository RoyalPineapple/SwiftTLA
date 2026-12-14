import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// Whether the benchmark runs. It is a measurement for the coordinator, not a check: run it with
/// `SWIFTTLA_EMITTER_GAP_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter EmitterGapBenchmarkTests`.
private var benchmarkRequested: Bool { ProcessInfo.processInfo.environment["SWIFTTLA_EMITTER_GAP_BENCHMARK"] != nil }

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

/// The cost of a generated machine's initial arrays (`SequenceMapping` over `1...n`) and of a step that
/// writes an array element before it branches. Before the emitter wrote both directly, the first went
/// through a set, a sort and a dictionary, and the second copied the whole array on every step.
@Suite("Generated initial arrays and element writes before a branch")
struct EmitterGapBenchmarkTests {
    @Test("makeMachine builds the six arrays of StronglyConnectedComponents; print its time",
          .enabled(if: benchmarkRequested), arguments: [1_000, 10_000, 100_000])
    func initialArrays(count: Int) throws {
        let configuration = StronglyConnectedComponents.Configuration(
            count: count, offsets: Array(repeating: 0, count: count + 1), targets: [])
        var length = 0
        let time = try fastest(rounds: 5) {
            let machine = try StronglyConnectedComponents.Machine.makeMachine(configuration: configuration)
            length = machine.state.index.count
        }
        #expect(length == count)
        print("emitter-gap-benchmark makeMachine states=\(count) time=\(time)"
            + " perElement=\(time / (6 * count))")
    }

    @Test("a run whose every step writes an element before its branches; print its time",
          .enabled(if: benchmarkRequested), arguments: [1_000, 10_000, 100_000])
    func elementWriteBeforeBranch(count: Int) throws {
        // Every value occurs twice, so each step takes one branch or the other and no count reaches three.
        let width = count / 2
        let input = (0..<count).map { $0 % width + 1 }
        let configuration = ElementWriteBeforeBranch.Configuration(width: width, input: input, limit: 2)
        var repeats = 0
        let time = try fastest(rounds: 5) {
            var machine = try ElementWriteBeforeBranch.Machine.makeMachine(configuration: configuration)
            _ = try machine.runToCompletion(maximumSteps: count + 3)
            repeats = machine.state.repeats
        }
        #expect(repeats == count - width)
        print("emitter-gap-benchmark elementWriteBeforeBranch steps=\(count) width=\(width) time=\(time)"
            + " perStep=\(time / count)")
    }
}
