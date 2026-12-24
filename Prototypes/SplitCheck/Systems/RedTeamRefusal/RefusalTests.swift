import SwiftTLA
import SwiftTLATesting
import Testing

// Full: NoUnacceptedMessage violated (the locked turnstile refuses the walker's push). Under the old rules both sides
// held (the stand-in dropped the guard; the harness set the refused push aside). Now R1 keeps the guard, so the walker
// side is violated, and the generated harness holds the turnstile `@Linked` (R5), so the turnstile side is violated
// too. NoUnacceptedMessage is never decided by pieces: the kit takes the full check's verdict.

@Test func refusalFullCheck() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated in full: the turnstile refuses the push") {
        found = try await #check(Walker.self)
    }
    let report = try #require(found)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func refusalWalkerSide() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated on the walker side: R1 keeps the turnstile's guard") {
        found = try await #check(WalkerWithTurnstileStandIn.self)
    }
    let report = try #require(found)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}

@Test func refusalTurnstileSide() async throws {
    var found: SwiftTLATesting.CheckReport?
    await withKnownIssue("violated on the turnstile side: the locked turnstile refuses the push") {
        found = try await #check(TurnstileHarness.self)
    }
    let report = try #require(found)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "violated")
}
