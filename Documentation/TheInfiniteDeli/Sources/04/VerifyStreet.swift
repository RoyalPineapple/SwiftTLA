import DeliMenu
import SwiftTLA
import SwiftTLATesting
import Testing

@Test func checkTheStreet() async throws {
    let report = try await #check(Street.self, configuration: .init(menu: [.reuben]), copies: [\.customers: 2])
    print("BEGIN street\n\(report)\nEND street")
    #expect(report.outcome == .held)
}
