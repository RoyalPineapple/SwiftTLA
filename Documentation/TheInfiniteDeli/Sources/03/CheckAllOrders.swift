import DeliMenu
import SwiftTLATesting
import Testing

@Test func checkAllOrders() async throws {
    let report = try await #check(Till.self, configuration: .init(buzzerCount: 3, menu: Set(MenuItem.allCases), portions: 1))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN combined\n\(report)\nEND combined")
}
