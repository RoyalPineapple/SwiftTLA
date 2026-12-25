import SortedMergeExampleModel
import Testing
@_spi(Checking) @testable import SwiftTLA

/// Every nondecreasing list over `values` with at most `maximumCount` elements.
private func sortedLists(over values: ClosedRange<Int>, maximumCount: Int) -> [[Int]] {
    var lists: [[Int]] = [[]]
    var longest: [[Int]] = [[]]
    for _ in 0..<maximumCount {
        longest = longest.flatMap { list in values.filter { $0 >= (list.last ?? $0) }.map { list + [$0] } }
        lists += longest
    }
    return lists
}

/// The sorted-merge example holds every claim for every pair of sorted inputs up to three values.
struct SortedMergeSweepTests {
    @Test func checkExhaustsEveryPairOfSortedInputsUpToThreeValues() throws {
        let lists = sortedLists(over: 0...2, maximumCount: 3)
        // 1 empty list, 3 of one value, 6 of two and 10 of three.
        #expect(lists.count == 20)
        for left in lists {
            for right in lists {
                let report = try SortedMergeChecks.run("pair", left: left, right: right).checkReport(maximumStates: 64)
                guard case .exhausted(let graph) = report.outcome else {
                    Issue.record("left \(left) right \(right): \(report.description)")
                    return
                }
                #expect(graph.temporalResults[.terminates]?.status == .satisfied, "left \(left) right \(right)")
            }
        }
    }
}
