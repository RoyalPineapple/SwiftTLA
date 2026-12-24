import SwiftTLA
import SwiftTLATesting
import Testing

// Unsound: the split says held, the full check says violated.
// Full: NoUnacceptedMessage violated (the locked turnstile refuses the walker's push).
// Walker side (stand-in without the dropped guard): held. Turnstile side (harness sets the refused push aside): held.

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
    let report = try await #check(WalkerWithTurnstileStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["NoUnacceptedMessage"]?.rawValue == "held")
}

@Test func refusalTurnstileSide() async throws {
    let report = try await #check(TurnstileHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.outcome == .held)
}
