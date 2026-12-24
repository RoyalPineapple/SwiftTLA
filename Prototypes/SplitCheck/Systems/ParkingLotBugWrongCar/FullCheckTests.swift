import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

// Planted bug in the lot (M): it answers for the car at the front of the lane but removes the car at the back.
// The lot's own claims still hold; only the gate's answersOnlyForAskers notices, through the lot's outputs
// (the front car is answered twice). Must be found in full and on the gate's side (the lane is kept).

// Full, the gate's own claim alone: the front car is answered twice.
@Test func fullCheckAnswersOnlyForAskers() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(answersOnlyForAskers)", isIntermittent: true) {
        found = try await #check(EntryGate.self, claims: \.answersOnlyForAskers)
    }
    let report = try #require(found)
    print("FULLCLAIM seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULLCLAIM")
    #expect(report.outcome == .violated("answersOnlyForAskers"))
}

// Gate's side, the same claim alone.
@Test func gateSideAnswersOnlyForAskers() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(answersOnlyForAskers)", isIntermittent: true) {
        found = try await #check(EntryGateWithLotControllerStandIn.self, claims: \.answersOnlyForAskers)
    }
    let report = try #require(found)
    print("HSIDECLAIM seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDECLAIM")
    #expect(report.outcome == .violated("answersOnlyForAskers"))
}

// Full: the shortest finding: the lot kept the car in its lane, so the same car arriving again is refused.
@Test func fullCheck() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(EntryGate.self)
    }
    let report = try #require(found)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}

// Gate's side: the stand-in keeps the lane, its guard and the bug.
@Test func gateSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(EntryGateWithLotControllerStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDHSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}

// Lot's side: oneCarABay and everyCarInTheLaneIsAnswered still hold. NoUnacceptedMessage violated: the generated harness holds the member `@Linked` (R5) and sends anything, which the member refuses somewhere; never decided by pieces, and the kit sweeps the harness for the member's invariants.
@Test func lotSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)", isIntermittent: true) {
        found = try await #check(LotControllerHarness.self)
    }
    let report = try #require(found)
    print("MSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDMSIDE")
    #expect(report.outcome == .violated("NoUnacceptedMessage"))
}
