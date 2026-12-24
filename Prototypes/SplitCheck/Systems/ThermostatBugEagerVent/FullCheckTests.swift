import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the furnace (M): shutting down vents one step of heat at once, so a shutdown before it has
// warmed takes warmth to -1 and fails the furnace's own warmthInRange. Only a cancel while igniting reaches
// that, and only if the shutdown arrives before the first `heat` step. Must be found. The old hand-written harness
// held the furnace `@Owned`, took no input while `heat` could run, and missed it (DESIGN.md hole (3)); the generated
// harness holds it `@Linked` (R5), so the shutdown can arrive first. Its own check stops at the first refused message
// (NoUnacceptedMessage), and the kit's sweep of the harness finds warmthInRange (RESULTS.md).

// Full (outcome text to be confirmed).
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(furnace.warmthInRange)", isIntermittent: true) {
        found = try await #check(Thermostat.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("furnace.warmthInRange"))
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

// Furnace's side: NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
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
