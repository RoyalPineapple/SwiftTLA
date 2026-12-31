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
        let trace = try #require(report.trace)
        #expect(trace.steps.count > 1)
    }

    @Test("A model with no process that ends with empty queues and nothing to do holds")
    func quietEndHolds() throws {
        let report = try checkReport(named: "QuietEchoDesk", claims: [], failing: [], fairness: nil,
                                     maximumStates: 1_000) { try _CheckedSubject<QuietEchoDesk>.initialMachines() }
        #expect(report.outcome == .held)
    }
}
