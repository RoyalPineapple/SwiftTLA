import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the gate (H): `leave` sends `depart` for any car that is not asking, even one that never
// got in. The real lot refuses that `depart` (its guard, Lot.swift:32), so the full check fails
// NoUnacceptedMessage. The guard reads the dropped field `parked`, so the stand-in has lost it: the gate's side
// holds, and the lot's side only sets the message aside. This is a hole in DESIGN.md's rules: a removed
// `#when` in an action loses a refusal, which is something the neighbour can see.

// Full: the lot refuses the ghost departure.
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(EntryGate.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}

// Gate's side: the stand-in takes every depart. A false held if the split trusts it.
@Test func gateSide() async throws {
    let start = Date()
    let report = try await #check(EntryGateWithLotControllerStandIn.self)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

// Lot's side: the harness sets the refused depart aside. Stopped: the literal DESIGN.md harness can do nothing after it sets a refused message aside, and the process has not finished (README).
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
