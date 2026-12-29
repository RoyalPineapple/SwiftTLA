import DeliMenu
import SwiftTLATesting
import Testing

@Test func checkTheStreet() async throws {
    let report = try await #check(Street.self, configuration: .init(menu: [.reuben]), copies: [\.customers: 2])
    print("BEGIN street\n\(report)\nEND street")
    #expect(report.outcome == .held)
    #expect(report.claims["customers.leftHungry"] == .reached)
    // The exported Street graph reserves the van inbox before the kitchen takes an order,
    // including orders that will not require another delivery.
    #expect(report.distinctStates == 17_162)
    #expect(report.transitions == 43_014)
    #expect(report.depth == 43)
}
