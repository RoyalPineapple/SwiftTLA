import SwiftTLA
import SwiftTLATesting
import Testing

// A false finding that replay must catch, and a harness that cannot be built (see Split/StockHarness.swift).
// Full: buyer.notBoth held. Shop side: buyer.notBoth violated (the stand-in answers yes twice).

@Test func reserveFullCheck() async throws {
    let report = try await #check(Shop.self)
    print("FULL\n\(report)\nENDFULL")
    #expect(report.outcome == .held)
}

@Test func reserveShopSide() async throws {
    let report = try await #check(ShopWithStockStandIn.self, failing: \.buyer.notBoth)
    print("HSIDE\n\(report)\nENDHSIDE")
    #expect(report.claims["buyer.notBoth"]?.rawValue == "violated")
}
