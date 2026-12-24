import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the furnace (M): shutting down vents one step of heat at once, so a shutdown before it has
// warmed takes warmth to -1 and fails the furnace's own warmthInRange. Only a cancel while igniting reaches
// that, and only if the shutdown arrives before the first `heat` step. In the harness the furnace is owned,
// so the harness takes no input while `heat` can run: the shutdown always arrives after the warm-up, and the
// furnace's side holds. Must be found; the split as designed misses it (DESIGN.md hole (3)).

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

// Furnace's side: misses the bug (the harness never delivers between ignite and the first heat). Stopped: the literal DESIGN.md harness can do nothing after it sets a refused message aside, and the process has not finished (README).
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
