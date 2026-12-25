import SwiftTLA
import SwiftTLATesting
import Testing

@Test func checkTheDesk() async throws {
    let report = try await #check(Desk.self)
    print("BEGIN desk")
    print(report)
    print("END desk")
}
