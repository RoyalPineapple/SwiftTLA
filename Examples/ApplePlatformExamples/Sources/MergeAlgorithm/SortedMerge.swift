import SwiftTLA
import SwiftTLAMacros

/// Merges two sorted lists of integers into one sorted list that holds each value once.
///
/// The inputs come from the configuration and never change. `leftTaken` and `rightTaken` count the
/// elements already consumed from each input. `pick` consumes the smaller next element into
/// `candidate`. `append` adds the candidate to `merged` when it differs from the last merged value,
/// which drops a value repeated inside one input as well as a value both inputs hold.
///
@TLAModel
public struct SortedMerge {
    enum Location: String, CaseIterable {
        case pick, finish, append
        case done = "Done"
    }

    public let left: [Int]
    public let right: [Int]
    public var leftTaken = 0
    public var rightTaken = 0
    public var candidate = 0
    public var merged: [Int] = []
    @Control var pc: Location = .pick

    @Assumption var sortedInputs: Bool {
        (0..<left.count).allSatisfy { index in index == 0 || left[index - 1] <= left[index] }
            && (0..<right.count).allSatisfy { index in index == 0 || right[index - 1] <= right[index] }
    }

    @Action("pick") mutating func pick() {
        require(pc == .pick)
        if leftTaken == left.count && rightTaken == right.count {
            pc = .finish
        } else {
            if rightTaken == right.count {
                candidate = left[leftTaken]
                leftTaken += 1
            } else if leftTaken == left.count {
                candidate = right[rightTaken]
                rightTaken += 1
            } else if left[leftTaken] <= right[rightTaken] {
                candidate = left[leftTaken]
                leftTaken += 1
            } else {
                candidate = right[rightTaken]
                rightTaken += 1
            }

            // A candidate equal to the last merged value is dropped: the loop picks again.
            if merged.isEmpty || merged[merged.count - 1] != candidate {
                pc = .append
            }
        }
    }

    @Action("finish") mutating func finish() {
        require(pc == .finish)
        pc = .done
    }

    @Action("append") mutating func append() {
        require(pc == .append)
        merged.append(candidate)
        pc = .pick
    }

    @Action("Terminating") mutating func Terminating() {
        require(pc == .done)
    }

    @Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.pick, .finish, .append]) }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        leftTaken >= 0 && leftTaken <= left.count
            && rightTaken >= 0 && rightTaken <= right.count
            && merged.count <= leftTaken + rightTaken
    }

    @Invariant("mergedIsStrictlyIncreasing") var mergedIsStrictlyIncreasing: Bool {
        (0..<merged.count).allSatisfy { index in index == 0 || merged[index - 1] < merged[index] }
    }

    @Invariant("mergedHoldsOnlyInputValues") var mergedHoldsOnlyInputValues: Bool {
        merged.allSatisfy { value in left.contains(value) || right.contains(value) }
    }

    @Invariant("finishedMergeHoldsEveryInputValue") var finishedMergeHoldsEveryInputValue: Bool {
        pc != .done || (left.allSatisfy { value in merged.contains(value) }
            && right.allSatisfy { value in merged.contains(value) })
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(pc == .done) }
}

extension SortedMerge.Configuration {
    /// A step limit no run reaches: one `pick` and at most one `append` for each input element, the
    /// `pick` that leaves the loop, and `finish`.
    public var stepBound: Int { 2 * (left.count + right.count) + 2 }
}
