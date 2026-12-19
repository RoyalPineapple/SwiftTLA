// The algorithm partitions a sequence and sorts its subranges.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LoopInvariance/Quicksort.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("Quicksort") @TLAModel
package struct QuicksortModel {
    @TLAName("Values") package let values: Set<Int>
    @TLAName("MaxSeqLen") package let maximumSequenceLength: Int

    @TLAName("seq") private(set) package var sequence: [Int]
    @TLAName("seq0") private(set) package var originalSequence: [Int]
    @TLAName("U") private(set) package var pendingRanges: Set<Set<Int>>

    var originalIndices: Set<Int> { Set(1...originalSequence.count) }
    var currentIndices: Set<Int> { Set(1...sequence.count) }
    var wellTyped: Bool {
        sequence.count >= 1 && sequence.count <= maximumSequenceLength
            && originalSequence.count >= 1 && originalSequence.count <= maximumSequenceLength
            && sequence.allSatisfy { value in values.contains(value) }
            && originalSequence.allSatisfy { value in values.contains(value) }
            && pendingRanges.allSatisfy { range in !range.isEmpty && range.isSubset(of: originalIndices) }
    }
    var permutation: Bool {
        sequence.count == originalSequence.count && originalIndices.allSatisfy { original in
            currentIndices.filter { index in sequence[index - 1] == originalSequence[original - 1] }.count
                == originalIndices.filter { index in originalSequence[index - 1] == originalSequence[original - 1] }.count
        }
    }
    var completedAndPendingRanges: Set<Set<Int>> {
        pendingRanges.union(Set(currentIndices.subtracting(Set(pendingRanges.flatMap { range in range }))
            .map { index in Set([index]) }))
    }

    init(values: Set<Int>, maximumSequenceLength: Int) {
        self.values = values
        self.maximumSequenceLength = maximumSequenceLength
        sequence = #anyOf(Array.all(of: values, counts: 1...maximumSequenceLength))
        originalSequence = sequence
        pendingRanges = Set([Set(1...sequence.count)])
    }

    @Assumption var validLength: Bool { maximumSequenceLength >= 0 }

    static func partitionMatches(
        _ candidate: [Int], _ previous: [Int], _ range: Set<Int>, _ pivot: Int, _ values: Set<Int>
    ) -> Bool {
        let indices = Set(1...previous.count)
        return values.allSatisfy { value in
            indices.filter { index in candidate[index - 1] == value }.count
                == indices.filter { index in previous[index - 1] == value }.count
        } && indices.subtracting(range).allSatisfy { index in candidate[index - 1] == previous[index - 1] }
            && range.allSatisfy { index in range.contains { other in candidate[index - 1] == previous[other - 1] } }
            && range.allSatisfy { left in
                range.allSatisfy { right in
                    left > pivot || pivot >= right || candidate[left - 1] <= candidate[right - 1]
                }
            }
    }

    @TLAName("Quicksort") @Process
    private static func sort() async throws {
        try await partitionOrRemoveSingleton()
    }

    @TLAName("a")
    @Step private mutating func partitionOrRemoveSingleton() throws -> Progress<Void> {
        if pendingRanges.isEmpty {
            return .completed()
        } else {
            let range = try #oneOf(pendingRanges)
            if range.count == 1 {
                pendingRanges.remove(range)
            } else {
                let lower = #choose(from: range) { value in range.allSatisfy { other in value <= other } }
                let upper = #choose(from: range) { value in range.allSatisfy { other in value >= other } }
                let pivot = try #oneOf(lower..<upper)
                let next = try #oneOf(Array.all(of: values, counts: sequence.count...sequence.count).filter { candidate in
                    Self.partitionMatches(candidate, sequence, range, pivot, values)
                })
                sequence = next
                pendingRanges.remove(range)
                pendingRanges.insert(Set(lower...pivot))
                pendingRanges.insert(Set((pivot + 1)...upper))
            }
            return .pending
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("PCorrect") @Invariant var resultCorrect: Bool {
        position != .finished || (permutation && currentIndices.allSatisfy { left in
            currentIndices.allSatisfy { right in left >= right || sequence[left - 1] <= sequence[right - 1] }
        })
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        wellTyped && (position != .finished || pendingRanges.isEmpty) && permutation
            && Set(completedAndPendingRanges.flatMap { range in range }) == originalIndices
            && completedAndPendingRanges.allSatisfy { range in
                // `lower..upper` is empty in TLA+ when lower > upper; a Swift range would stop the process there.
                originalIndices.contains { lower in
                    originalIndices.contains { upper in lower <= upper ? range == Set(lower...upper) : range.isEmpty }
                }
                    && completedAndPendingRanges.allSatisfy { other in
                        range == other || (range.intersection(other).isEmpty && range.allSatisfy { left in
                            other.allSatisfy { right in left >= right || sequence[left - 1] <= sequence[right - 1] }
                        })
                    }
            }
    }

    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(position == .finished) }
}

package enum QuicksortChecks {
    package typealias Run = QuicksortModel.Machine.ValidationScenario

    package static let mcQuicksort = run("MCQuicksort", .init(values: [1, 2, 3], maximumSequenceLength: 4))
    package static let shortSequences = run("ShortSequences", .init(values: [0, 2], maximumSequenceLength: 3))
    package static let scenarios = [mcQuicksort, shortSequences]

    private static func run(_ name: String, _ configuration: QuicksortModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .PCorrect, .Inv, .Termination])
    }
}
