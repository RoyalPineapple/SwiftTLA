@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// A message waits and no step at all can run, inputs included: the export's invariant `NoStuckMailbox`, which TLC
/// reports. `#check` reports the same finding.
struct StuckMailboxCheckTests {
    @Test("Two mailboxes that each wait for room the other holds, with no input left, violate NoStuckMailbox")
    func circularRoomWait() throws {
        let report = try checkReport(named: "StuckEchoDesk", claims: [], failing: [], fairness: nil,
                                     maximumStates: 1_000) { try _CheckedSubject<StuckEchoDesk>.initialMachines() }
        #expect(report.outcome == .violated("NoStuckMailbox"))
        #expect(report.claims["NoStuckMailbox"] == .violated)
        let trace = try #require(report.trace)
        #expect(trace.steps.count > 1)
    }

    @Test("A model with no process that ends with empty queues and nothing to do holds")
    func quietEndHolds() throws {
        let report = try checkReport(named: "QuietEchoDesk", claims: [], failing: [], fairness: nil,
                                     maximumStates: 1_000) { try _CheckedSubject<QuietEchoDesk>.initialMachines() }
        #expect(report.outcome == .held)
    }

    @Test("A stuck state that a constraint turns away is still judged, as TLC judges it")
    func stuckPastTheConstraint() throws {
        let report = try checkReport(named: "ConstrainedEchoDesk", claims: [], failing: [], fairness: nil,
                                     maximumStates: 1_000) { try _CheckedSubject<ConstrainedEchoDesk>.initialMachines() }
        #expect(report.outcome == .violated("NoStuckMailbox"))
        #expect(report.claims["NoStuckMailbox"] == .violated)
    }

    @Test("A stop with empty mailboxes found first never lets NoStuckMailbox count as held")
    func earlierStopLeavesStuckUndecided() throws {
        let report = try checkReport(named: "TwoStopsEchoDesk", claims: [], failing: [], fairness: nil,
                                     maximumStates: 1_000) { try _CheckedSubject<TwoStopsEchoDesk>.initialMachines() }
        #expect(report.outcome != .held)
        #expect(report.claims["NoStuckMailbox"] != .held)
    }

    @Test("A step that changes nothing but can always run keeps every message from being stuck, as ENABLED does")
    func alwaysEnabledStepHolds() throws {
        let report = try checkReport(named: "StutterEchoDesk", claims: [], failing: [], fairness: nil,
                                     maximumStates: 1_000) { try _CheckedSubject<StutterEchoDesk>.initialMachines() }
        #expect(report.outcome == .held)
    }
}
