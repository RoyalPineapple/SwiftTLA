import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// The correct system: every claim holds, in full and on both sides of the wall.

// Full.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(EntryGate.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Gate's side (its liveness verdict is not used: the wall lost a guard).
@Test func gateSide() async throws {
    let start = Date()
    let report = try await #check(EntryGateWithLotControllerStandIn.self)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

// Lot's side. Stopped: the literal DESIGN.md harness can do nothing after it sets a refused message aside, and the process has not finished (README).
@Test func lotSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(LotControllerHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .stopped)
}
