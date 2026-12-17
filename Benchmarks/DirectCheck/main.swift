import Foundation
import SwiftTLADirect

// Checks PaxosCommit by running its own compiled methods, and compares the graph's size with pinned TLC's.
// Pinned TLC on the published configuration (two managers, three acceptors, ballots 0 and 1) finds 1,321,761
// distinct states and writes 15,242,978 edge records. The generated machine counts 14,004,656 distinct edges for
// each state and action. A different count fails the run.
let clock = ContinuousClock()
var report: DirectCheckReport<PaxosCommitDirectModel>?
let elapsed = clock.measure {
    report = check(
        PaxosCommitDirectModel(quorums: [[.a1, .a2], [.a1, .a3], [.a2, .a3]]),
        comparison: .fingerprint64, recordsTrace: false
    )
}
guard let report else { preconditionFailure("The check returned no report.") }
print("PaxosCommit: \(report.states) states, \(report.transitions) transitions, \(report.distinctEdges) distinct edges,"
    + " depth \(report.depth), \(elapsed)")
let matchesPinnedTLC = report.outcome == .holds && report.states == 1_321_761 && report.transitions == 15_242_978
    && report.distinctEdges == 14_004_656 && report.depth == 27
print(matchesPinnedTLC ? "The counts equal pinned TLC's." : "The counts differ from pinned TLC's.")
exit(matchesPinnedTLC ? 0 : 1)
