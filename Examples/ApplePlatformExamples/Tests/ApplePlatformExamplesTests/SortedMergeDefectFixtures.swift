import SwiftTLA
import SwiftTLAMacros

/// The sorted merge with one defect: using up either input ends the loop.
/// The test checks and replays the generated machine on inputs that leave a tail.
@TLAModel
struct TailDroppingMerge {
    let left: [Int]
    let right: [Int]
    private(set) var leftTaken = 0
    private(set) var rightTaken = 0
    private(set) var candidate = 0
    private(set) var merged: [Int] = []

    @Assumption var sortedInputs: Bool {
        (0..<left.count).allSatisfy { index in index == 0 || left[index - 1] <= left[index] }
            && (0..<right.count).allSatisfy { index in index == 0 || right[index - 1] <= right[index] }
    }

    @Process("TailDroppingMerge") private static func merge() async throws {
        while try await pick() {
            try await append()
        }
        try await finish()
    }

    private mutating func pick() -> Progress<Bool> {
        if leftTaken == left.count || rightTaken == right.count {
            return .completed(false)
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
                return .completed(true)
            } else {
                return .pending
            }
        }
    }

    private mutating func append() {
        merged.append(candidate)
    }

    private func finish() {}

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
        position != .finished || (left.allSatisfy { value in merged.contains(value) }
            && right.allSatisfy { value in merged.contains(value) })
    }

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(position == .finished) }
}
