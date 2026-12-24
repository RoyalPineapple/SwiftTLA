import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the catalogue (M): serving a hold, it lends the copy but never crosses the hold off.
// The catalogue's own claim (copiesStayInRange) still holds; the desk's noMixUps notices, through the
// catalogue's outputs, when the same hold is served again. Must be found in full and on the desk's side.

// Full, the desk's own claim alone: the same hold is served a second time.
@Test func fullCheckNoMixUps() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(noMixUps)", isIntermittent: true) {
        found = try await #check(Desk.self, claims: \.noMixUps)
    }
    let report = try #require(found)
    print("FULLCLAIM seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULLCLAIM")
    #expect(report.outcome == .violated("noMixUps"))
}

// Full: the shortest finding: the reader whose hold was never crossed off asks again and is refused.
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(Desk.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}

// Desk's side: the stand-in keeps the catalogue's guards (R1), so its first finding is the same refusal as in full.
@Test func deskSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(DeskWithCatalogueStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}

// Catalogue's side: copiesStayInRange still holds. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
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
