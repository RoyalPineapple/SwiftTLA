import Foundation
import SwiftTLA
import Testing

/// Whether the measurements run. They are not checks of speed: run them with
/// `SWIFTTLA_INITIALIZATION_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter InitializationBenchmarkTests`.
private var benchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_INITIALIZATION_BENCHMARK"] == "1"
}

/// Prints one line for each timed run of `body`, in the order they ran, after one untimed run.
private func printSamples(_ label: String, iterations: Int, _ body: () throws -> Void) rethrows {
    try body()
    for sample in 1...7 {
        let start = ContinuousClock.now
        try body()
        let elapsed = ContinuousClock.now - start
        print("initialization-benchmark \(label) iterations=\(iterations) sample=\(sample) time=\(elapsed)")
    }
}

struct InitializationBenchmarkTests {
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

    private func measure(_ shape: String, fields: Int, last: [Int], _ starts: () throws -> [Int]) throws {
        let iterations = 1_000
        var result: [Int] = []
        try printSamples("shape=\(shape) fields=\(fields)", iterations: iterations) {
            for _ in 0..<iterations { result = try starts() }
        }
        #expect(result == last)
    }
}
