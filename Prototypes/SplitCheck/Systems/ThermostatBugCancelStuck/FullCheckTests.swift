import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the thermostat (H): `satisfied` may cancel while the furnace is still igniting. If the
// shutdown reaches the furnace before it has warmed at all, the furnace never cools (it is not warm) and
// never says `cold`: the thermostat waits in `stopping` for good, and the system stops. The stand-in can say
// `cold` at any time, so the thermostat's side never stops: a stop is not a safety claim the stand-in
// preserves (it has more behaviours, not fewer). Must be found; the split as designed misses it.

// Full: stops with the thermostat in `stopping` (outcome text to be confirmed).
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(Thermostat.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .stopped)
}

// Thermostat's side: never stops; backToOff fails as in the base (spurious).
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

// Furnace's side: the furnace is unchanged. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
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
