import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the desk (H): on `onHold` it marks the reader idle, so the reader may ask again while the
// hold stands. The catalogue refuses a second request from a reader with a hold (its guard, kept by the
// stand-in), and a later loan from the hold surprises the desk. Must be found in full and on the desk's side.

// Full, the desk's own claim alone: with NoUnacceptedMessage left out, the refused second request is a stop, found before any mix-up.
@Test func fullCheckNoMixUps() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(Desk.self, claims: \.noMixUps)
    }
    let report = try #require(found)
    print("FULLCLAIM seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULLCLAIM")
    #expect(report.outcome == .stopped)
}

// Desk's side, the same claim alone: with NoUnacceptedMessage left out, the refused request stops the search first.
@Test func deskSideNoMixUps() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(DeskWithCatalogueStandIn.self, claims: \.noMixUps)
    }
    let report = try #require(found)
    print("HSIDECLAIM seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDECLAIM")
    #expect(report.outcome == .stopped)
}

// Full: the shortest finding is the reader's second request, refused.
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

// Desk's side: the stand-in keeps the guard that refuses it.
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

// Catalogue's side: the catalogue is unchanged. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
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
