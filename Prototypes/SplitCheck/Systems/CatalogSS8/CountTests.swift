import SwiftTLA
import SwiftTLATesting
import Testing

// Catalog SS8. Fixed product must: never say "any menu" when a count of a collection holding the value is used.

@Test func ss8ThreeFillings() async throws {
    let report = await observe("SS8 three", { try await #check(ThreeFillingGrill.self) })
    #expect(report?.claims["atMostTwoKinds"]?.rawValue == "violated")
}

@Test func ss8TwoFillings() async throws {
    let report = await observe("SS8 two", { try await #check(TwoFillingGrill.self) })
    #expect(report?.outcome == .held)
    print("SUMMARY SS8 two swaps=\(String(describing: report?.swappedSearches)) unavailable=\(String(describing: report?.swapsUnavailable))")
}
