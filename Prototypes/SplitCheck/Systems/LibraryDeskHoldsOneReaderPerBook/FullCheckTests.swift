import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Must hold: the desk claims at most one reader reads each book (true: one copy each, and the desk marks a
// reader idle before the copy goes back). The claim depends on the catalogue's private copies, which the
// stand-in drops: the desk's side finds a run the real system does not have. The replay must fail and the
// claim must be checked in full (held).

// Full.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Desk.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Desk's side: spurious, the stand-in lends the same book twice.
@Test func deskSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(oneReaderPerBook)", isIntermittent: true) {
        found = try await #check(DeskWithCatalogueStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("oneReaderPerBook"))
}

// Catalogue's side: the catalogue is unchanged. Stopped: the literal DESIGN.md harness can do nothing after it sets a refused message aside, and the process has not finished (README).
@Test func catalogueSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(CatalogueHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .stopped)
}
