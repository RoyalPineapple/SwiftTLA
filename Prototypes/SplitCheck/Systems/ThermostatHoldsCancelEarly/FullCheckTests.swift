import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Must hold: as ThermostatBugCancelStuck, the thermostat may cancel while igniting, but the furnace says
// `cold` at once when it is shut down before it has warmed. Nothing stops; every claim holds in full.

// Full.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Thermostat.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Thermostat's side: backToOff fails as in the base (spurious, liveness: full).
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

// Furnace's side. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
@Test func furnaceSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(FurnaceHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}
