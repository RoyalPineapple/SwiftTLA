// A loop accumulates the sum of a sequence and relates the partial sum to the elements already
// visited.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LoopInvariance/SumSequence.tla

import SwiftTLA
import SwiftTLAMacros

/// The upstream proof example's unbounded sequence-summing algorithm.
@Fair
@TLAName("SumSequence") @TLAModel
package struct SumSequenceModel {
    @TLAName("Values") package let values: Set<Int>

    private(set) package var seq: [Int]
    private(set) package var sum = 0
    private(set) package var n = 1

    var wellTyped: Bool {
        Array.all(of: values).contains(seq) && n >= 1 && n <= seq.count + 1
    }

    init(values: Set<Int>) {
        self.values = values
        seq = #anyOf(Array.all(of: values))
    }

    @TLAName("SeqSum")
    static func sequenceSum(_ current: [Int]) -> Int {
        current.isEmpty ? 0 : current[0] + sequenceSum(Array(current.dropFirst()))
    }

    @TLAName("SumSequence") @Process
    private static func sumSequence() async throws {
        try await accumulate()
    }

    @TLAName("a")
    @Step private mutating func accumulate() -> Progress<Void> {
        if n <= seq.count {
            sum += seq[n - 1]
            n += 1
            return .pending
        } else {
            return .completed()
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("Inv") @Invariant var invariant: Bool {
        wellTyped && sum == Self.sequenceSum(seq.prefix(length: n - 1)) && (position != .finished || n == seq.count + 1)
    }

    @TLAName("PCorrect") @Invariant var correctness: Bool { position != .finished || sum == Self.sequenceSum(seq) }
    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(position == .finished) }
}
