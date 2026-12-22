import DeliMenu
import SwiftTLATesting
import Testing

@Test func checkAllBuzzers() async throws {
    let report = try await #check(Till.self, configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN five\n\(report)\nEND five")
}

@Test func checkAllFillings() async throws {
    let report = try await #check(Till.self, configuration: .init(buzzerCount: 3, menu: Set(MenuItem.allCases)))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN deli\n\(report)\nEND deli")
}
