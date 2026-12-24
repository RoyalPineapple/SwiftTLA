import SwiftTLA
import SwiftTLATesting
import Testing

// Full: NoUnacceptedMessage violated (`#oneOf` over the empty shelf has no successor). Cook side: violated
// too (R1 keeps the shelf: the `#oneOf` set decides a refusal). Pantry side
// (the generated harness holds the pantry `@Linked`, R5): the refused `take` fails NoUnacceptedMessage there too,
// which is never decided by pieces and goes to the full check.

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
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated on the cook side: the stand-in keeps the shelf (R1)") {
        found = try await #check(CookWithPantryStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func choicePantrySide() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated on the pantry side: the pantry cannot take `take`") {
        found = try await #check(PantryHarness.self)
    }
    let report = try #require(found)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}
