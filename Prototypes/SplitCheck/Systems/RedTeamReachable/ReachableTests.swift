import SwiftTLA
import SwiftTLATesting
import Testing

// Unsound claim table. Full: headsCanShow and coin.flippedTwice not reached. Player side: headsCanShow reached
// (the stand-in's free choice says heads). Coin side: coin.flippedTwice reached (the harness sends twice; the player
// tosses once). Note: the report's outcome is `.held` in all three; only `claims` tells them apart.

@Test func reachableFullCheck() async throws {
    let report = try await #check(Player.self)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.claims["headsCanShow"]?.rawValue == "notReached")
    #expect(report.claims["coin.flippedTwice"]?.rawValue == "notReached")
}

@Test func reachablePlayerSide() async throws {
    let report = try await #check(PlayerWithCoinStandIn.self)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["headsCanShow"]?.rawValue == "reached")
}

@Test func reachableCoinSide() async throws {
    let report = try await #check(CoinHarness.self)
    print("MSIDE\n\(report)\nENDMSIDE")
    #expect(report.claims["coin.flippedTwice"]?.rawValue == "reached")
}
