import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// The correct system: every claim holds, in full and on both sides of the wall.

// Full.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Desk.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Desk's side (its liveness verdict is not used: serveHold lost a condition).
@Test func deskSide() async throws {
    let start = Date()
    let report = try await #check(DeskWithCatalogueStandIn.self)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .held)
}

// Catalogue's side. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
@Test func catalogueSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(CatalogueHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}
