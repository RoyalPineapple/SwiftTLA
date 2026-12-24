import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Must hold: the gate claims never more cars inside than there are bays (true: the lot only says `enter` for
// a free bay, and the gate lets a car out before the lot frees its bay). The claim depends on the lot's private
// bays, which the stand-in drops: the gate's side finds a run the real system does not have. The replay must
// fail and the claim must be checked in full (held).

// Full: the gate's inside set is always a subset of the lot's parked cars.
@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(EntryGate.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

// Gate's side: spurious, the stand-in says `enter` three times.
@Test func gateSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(neverMoreCarsThanBays)", isIntermittent: true) {
        found = try await #check(EntryGateWithLotControllerStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("neverMoreCarsThanBays"))
}

// Lot's side: the lot is unchanged. Stopped: the literal DESIGN.md harness can do nothing after it sets a refused message aside, and the process has not finished (README).
@Test func lotSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: stopped", isIntermittent: true) {
        found = try await #check(LotControllerHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .stopped)
}
