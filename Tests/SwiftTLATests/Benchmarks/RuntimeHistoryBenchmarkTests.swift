import Foundation
import SwiftTLA
import Testing

/// Whether the measurements run. They are not checks of speed: run them with
/// `SWIFTTLA_RUNTIME_HISTORY_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter RuntimeHistoryBenchmarkTests`.
private var benchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_RUNTIME_HISTORY_BENCHMARK"] == "1"
}

/// Prints one line for each timed run of `body`, in the order they ran, after one untimed run.
private func printSamples(_ label: String, iterations: Int, _ body: () throws -> Void) rethrows {
    try body()
    for sample in 1...7 {
        let start = ContinuousClock.now
        try body()
        let elapsed = ContinuousClock.now - start
        print("runtime-history-benchmark \(label) iterations=\(iterations) sample=\(sample) time=\(elapsed)")
    }
}

@Suite(.serialized)
struct RuntimeHistoryBenchmarkTests {
    @Test("Initialization of one, four and sixteen fields; print its time", .enabled(if: benchmarkRequested))
    func initialization() throws {
        try measure("literal", fields: 1, last: [0, 1]) {
            try OneFieldInitialization.Machine.initialOutcomes().states.map(\.state.f0)
        }
        try measure("literal", fields: 4, last: [3, 3]) {
            try FourLiteralInitialization.Machine.initialOutcomes().states.map(\.state.f3)
        }
        try measure("dependent", fields: 4, last: [3, 4]) {
            try FourDependentInitialization.Machine.initialOutcomes().states.map(\.state.f3)
        }
        try measure("literal", fields: 16, last: [15, 15]) {
            try SixteenLiteralInitialization.Machine.initialOutcomes().states.map(\.state.f15)
        }
        try measure("dependent", fields: 16, last: [15, 16]) {
            try SixteenDependentInitialization.Machine.initialOutcomes().states.map(\.state.f15)
        }
    }

    @Test("Sequence append and replace on unique and shared buffers; print their time",
          .enabled(if: benchmarkRequested), arguments: [16, 256, 4_096, 65_536])
    func sequenceWrites(size: Int) throws {
        let iterations = 1_000
        let original = Array(0..<size)

        // The append is undone each time, so the buffer keeps its size, its capacity and its one owner.
        var unique = original
        unique.reserveCapacity(size + 1)
        var total = 0
        printSamples("operation=append ownership=unique size=\(size)", iterations: iterations) {
            total = 0
            for value in 0..<iterations {
                _nativeSequenceAppendInPlace(&unique, value)
                total += unique.removeLast()
            }
        }
        #expect(total == iterations * (iterations - 1) / 2 && unique == original)

        printSamples("operation=replace ownership=unique size=\(size)", iterations: iterations) {
            for value in 0..<iterations {
                _nativeSequenceReplaceInPlace(&unique, at: value % size + 1, with: value)
            }
        }
        #expect(unique[(iterations - 1) % size] == iterations - 1)

        // `original` still owns the buffer at each write, so each iteration copies it once.
        printSamples("operation=append ownership=shared size=\(size)", iterations: iterations) {
            total = 0
            for value in 0..<iterations {
                var copy = original
                _nativeSequenceAppendInPlace(&copy, value)
                total += copy[size]
            }
        }
        #expect(total == iterations * (iterations - 1) / 2)

        printSamples("operation=replace ownership=shared size=\(size)", iterations: iterations) {
            total = 0
            for value in 0..<iterations {
                var copy = original
                _nativeSequenceReplaceInPlace(&copy, at: value % size + 1, with: value)
                total += copy[value % size]
            }
        }
        #expect(total == iterations * (iterations - 1) / 2)
        #expect(original == Array(0..<size))
    }

    private func measure(_ shape: String, fields: Int, last: [Int], _ starts: () throws -> [Int]) throws {
        let iterations = 1_000
        var result: [Int] = []
        try printSamples("operation=initialize shape=\(shape) fields=\(fields)", iterations: iterations) {
            for _ in 0..<iterations { result = try starts() }
        }
        #expect(result == last)
    }
}
