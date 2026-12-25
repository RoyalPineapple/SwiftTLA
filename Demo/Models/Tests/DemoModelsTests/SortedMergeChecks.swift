import MergeAlgorithm
import SwiftTLA
import SwiftTLATesting
import Testing

/// Each check covers every claim of the merge: its invariants and that it terminates.
@Suite struct SortedMergeChecks {
    @Test func bothInputsEmpty() async throws {
        let report = try await #check(SortedMerge.self, configuration: .init(left: [], right: []), maximumStates: 64)
        #expect(report.outcome == .held)
    }

    @Test func onlyTheLeftInput() async throws {
        let report = try await #check(SortedMerge.self, configuration: .init(left: [0, 0, 1], right: []), maximumStates: 64)
        #expect(report.outcome == .held)
    }

    @Test func onlyTheRightInput() async throws {
        let report = try await #check(SortedMerge.self, configuration: .init(left: [], right: [2, 2]), maximumStates: 64)
        #expect(report.outcome == .held)
    }

    @Test func interleavedInputs() async throws {
        let report = try await #check(SortedMerge.self, configuration: .init(left: [1, 4, 6], right: [2, 3, 7]),
                                      maximumStates: 64)
        #expect(report.outcome == .held)
    }

    @Test func sharedAndRepeatedValues() async throws {
        let report = try await #check(SortedMerge.self, configuration: .init(left: [1, 3, 3, 5], right: [2, 3, 5, 5]),
                                      maximumStates: 64)
        #expect(report.outcome == .held)
    }

    /// 1 is merged, the left input is used up, and the defective loop stops before 2.
    @Test func mergeThatDropsTheRestOfTheLongerInputFails() async throws {
        let report = try await #check(TailDroppingMerge.self, configuration: .init(left: [1], right: [2]),
                                      claims: \.mergedIsStrictlyIncreasing, failing: \.finishedMergeHoldsEveryInputValue,
                                      maximumStates: 64)
        #expect(report.outcome == .violated("finishedMergeHoldsEveryInputValue"))
        #expect(report.trace?.steps.count == 5)
    }
}
