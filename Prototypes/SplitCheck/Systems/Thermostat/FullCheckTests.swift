import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// The correct system: every claim holds in full. On the thermostat's side the safety claims hold, and
// backToOff fails: the stand-in's fair `heat` step may always take its do-nothing branch. That liveness verdict
// is not used (heat lost its guard), so backToOff is checked in full.

// Full.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Thermostat.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Thermostat's side: spurious liveness finding, not used.
@Test func thermostatSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(backToOff)", isIntermittent: true) {
        found = try await #check(ThermostatWithFurnaceStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("backToOff"))
}

// Furnace's side. Stopped: the literal DESIGN.md harness can do nothing after it sets a refused message aside, and the process has not finished (README).
@Test func furnaceSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(FurnaceHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .stopped)
}
