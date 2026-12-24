import SwiftTLA
import SwiftTLATesting
import Testing

@Test func checkClosingTime() async throws {
    let report = try await #check(ClosingDeli.self)
    #expect(report.outcome == .held)
    #expect(report.witnesses.count == 1)
    print("BEGIN closing\n\(report)\nEND closing")
}
