// Binary search narrows an interval in a sorted sequence until it finds the target or exhausts
// the interval.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/LoopInvariance/BinarySearch.tla

import SwiftTLA
import SwiftTLAMacros

/// The published bounded PlusCal binary-search model.
///
/// The input is an assumption: `seq` is selected from the finite set of
/// nondecreasing sequences. Each midpoint probe and the final exit use the
/// published label `a`.
@Fair
@TLAName("BinarySearch") @TLAModel
package struct BinarySearchModel {
    @TLAName("Values") package let values: Set<Int>
    @TLAName("MaxSeqLen") package let maximumSequenceLength: Int

    @TLAName("seq") private(set) package var sortedValues: [Int]
    @TLAName("val") private(set) package var searchValue: Int
    private(set) package var low = 1
    private(set) package var high: Int
    private(set) package var result = 0

    var containsValue: Bool { sortedValues.contains(searchValue) }
    var wellTyped: Bool {
        sortedValues.count >= 1 && sortedValues.count <= maximumSequenceLength
            && (0..<sortedValues.count).allSatisfy { index in
                values.contains(sortedValues[index]) && ((index + 1)..<sortedValues.count).allSatisfy { other in
                    sortedValues[index] <= sortedValues[other]
                }
            }
            && values.contains(searchValue) && low >= 1 && low <= sortedValues.count + 1
            && high >= 0 && high <= sortedValues.count && result >= 0 && result <= sortedValues.count
    }

    init(values: Set<Int>, maximumSequenceLength: Int) {
        self.values = values
        self.maximumSequenceLength = maximumSequenceLength
        sortedValues = #anyOf(Array.allSorted(of: values, counts: 1...maximumSequenceLength))
        searchValue = #anyOf(values)
        high = sortedValues.count
    }

    @Assumption var validLength: Bool { maximumSequenceLength >= 0 }

    @TLAName("BinarySearch") @Process
    private static func search() async throws {
        try await probeMidpointOrFinish()
    }

    @TLAName("a")
    @Step private mutating func probeMidpointOrFinish() -> Progress<Void> {
        if low <= high && result == 0 {
            let mid = (low + high) / 2
            let middleValue = sortedValues[mid - 1]
            if middleValue == searchValue {
                result = mid
            } else if searchValue < middleValue {
                high = mid - 1
            } else {
                low = mid + 1
            }
            return .pending
        } else {
            return .completed()
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }

    @TLAName("Inv") @Invariant var invariant: Bool {
        wellTyped && (result == 0 || (sortedValues.count > 0 && sortedValues[result - 1] == searchValue))
            && (position == .finished || (containsValue ? (low...high).contains { index in sortedValues[index - 1] == searchValue }
                : result == 0))
            && (position != .finished || result != 0 || !containsValue)
    }

    @Invariant var resultCorrect: Bool {
        position != .finished || (containsValue ? sortedValues[result - 1] == searchValue : result == 0)
    }

    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(position == .finished) }
}

package enum BinarySearchChecks {
    package typealias Run = BinarySearchModel.Machine.ValidationScenario

    package static let mcBinarySearch = run("MCBinarySearch", .init(values: [1, 2, 3, 4, 5], maximumSequenceLength: 8))
    package static let shortSequences = run("ShortSequences", .init(values: [0, 2, 5], maximumSequenceLength: 3))
    package static let scenarios = [mcBinarySearch, shortSequences]

    private static func run(_ name: String, _ configuration: BinarySearchModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .Inv, .resultCorrect, .Termination])
    }
}
