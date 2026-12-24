import SplitShared
import SwiftTLA
import SwiftTLATesting
import Foundation
import Testing

@Test func fullCheck() async throws {
    let start = Date()
    let report = try await #check(Deli.self)
    print("FULL seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDFULL")
}

@Test func deliSide() async throws {
    let start = Date()
    // A false liveness finding: the stand-in may refuse every order forever, the real kitchen can't.
    // Liveness across a wall goes to the full check, which holds (see ReplayTests.swift).
    let report = try await #check(DeliWithKitchenStandIn.self, failing: \.everyBuzzerComesBack)
    print("DELISIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDDELISIDE")
}

// The harness sends anything, and the kitchen refuses an order for a buzzer already on its rail: NoUnacceptedMessage,
// which is never decided by pieces. The kitchen's own invariants are left to the kit's sweep of the harness.
@Test func kitchenSide() async throws {
    let start = Date()
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("expected finding: violated(NoUnacceptedMessage)") {
        found = try await #check(KitchenHarness.self)
    }
    let report = try #require(found)
    print("KITCHENSIDE seconds=\(Date().timeIntervalSince(start))\n\(report)\nENDKITCHENSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}
