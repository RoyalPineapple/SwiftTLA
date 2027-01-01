import DeliMenu
import SwiftTLATesting
import Testing

@Test func checkTheStreet() async throws {
    let report = try await #check(Street.self, configuration: .init(menu: [.reuben]), copies: [\.customers: 2])
    print("BEGIN street\n\(report)\nEND street")
    #expect(report.outcome == .held)
    #expect(report.claims["customers.leftHungry"] == .reached)
    // Two customers and one Reuben on the menu. The chapter quotes these numbers.
    #expect(report.distinctStates == 19_934)
    #expect(report.transitions == 54_162)
    #expect(report.depth == 43)
}
