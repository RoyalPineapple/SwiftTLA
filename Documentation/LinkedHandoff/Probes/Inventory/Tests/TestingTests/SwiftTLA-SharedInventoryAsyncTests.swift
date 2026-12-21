import SwiftTLA
import SwiftTLATesting
import Testing

@Test func twoClientsShareTheLastUnit() async throws {
    let report = try await #check(Store.self)
    #expect(report.claims["noDoubleAllocation"] == .held)
    #expect(report.claims["successRequiresAnswer"] == .held)
    #expect(report.claims["exactlyOneAfterBothAnswers"] == .held)
    #expect(report.claims["completed"] == .held)
    #expect(report.claims["checkoutWins"] == .reached)
    #expect(report.claims["warehouseWins"] == .reached)

    for (claim, winner, loser) in [("checkoutWins", "checkout", "warehouse"),
                                   ("warehouseWins", "warehouse", "checkout")] {
        let trace = try #require(report.witnesses[claim])
        #expect(trace.steps.count == 9)
        let messages = trace.steps.compactMap(\.turn).flatMap(\.events.delivered)
        let requests = messages.filter { $0.receiver == "inventory" }
        let replies = messages.filter { $0.sender == "inventory" }
        #expect(requests.map(\.sender) == [winner, loser])
        #expect(replies.map(\.receiver) == [winner, loser])
        #expect(replies.map(\.arguments) == [[.bool(true)], [.bool(false)]])
    }
}
