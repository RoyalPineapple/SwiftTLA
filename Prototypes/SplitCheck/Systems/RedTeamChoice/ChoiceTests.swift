import SwiftTLA
import SwiftTLATesting
import Testing

// Caught only by the door promise. Full: NoUnacceptedMessage violated (`#oneOf` over the empty shelf has no
// successor). Cook side: held. Pantry side: everyMessageLeavesTheDoor violated. DESIGN.md sends that liveness finding
// to a full check but does not say which claim; only a full check of NoUnacceptedMessage (or of the whole wall)
// gets the right answer.

@Test func choiceFullCheck() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated in full: the pantry cannot take `take`") {
        found = try await #check(Cook.self)
    }
    let report = try #require(found)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func choiceCookSide() async throws {
    let report = try await #check(CookWithPantryStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "held")
}

@Test func choicePantrySide() async throws {
    let report = try await #check(PantryHarness.self, failing: \.everyMessageLeavesTheDoor)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.claims["everyMessageLeavesTheDoor"]?.rawValue == "violated")
}
