import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the furnace (M): it reads the dial only the first time it lights its pilot, so a second
// heating cycle at another level reports the first cycle's level. The furnace's own claim (warmthInRange)
// holds; the thermostat's runningAtTheAskedLevel notices, through the furnace's `reached(level:)`.
// Must be found in full and on the thermostat's side (the stand-in keeps `target`, and the test of the
// dropped `pilotLit` becomes a free choice that may skip the write).

// Full: low, then high, reports low.
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(runningAtTheAskedLevel)", isIntermittent: true) {
        found = try await #check(Thermostat.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("runningAtTheAskedLevel"))
}

// Thermostat's side: the free choice skips `target = level`.
@Test func thermostatSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(runningAtTheAskedLevel)", isIntermittent: true) {
        found = try await #check(ThermostatWithFurnaceStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("runningAtTheAskedLevel"))
}

// Furnace's side: warmthInRange still holds. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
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
