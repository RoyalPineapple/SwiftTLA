import DeliMenu
import SwiftTLATesting
import Testing

@Test func checkAllOrders() async throws {
    let report = try await #check(Till.self, configuration: .init(menu: [.reuben]))
    #expect(report.outcome == .held)
    #expect(!report.claims.values.contains(.notReached))
    print("BEGIN combined\n\(report)\nEND combined")
}
