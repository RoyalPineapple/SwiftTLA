@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// A model with members makes one claim for each id, as a single model does. `PerIdSystemTLCTests` compares both tills
/// with TLC.
@Suite("A model with a linked member makes a claim for each id")
struct PerIdSystemTests {
    @Test("The two pickup bindings make independent fairness promises")
    func pickupPromises() throws {
        let start = try _CheckedSubject<BuzzerTill>(configuredWith: .init())
        let conditions = try start.fairnessConditions()
        for id in 1...2 {
            let pickup = conditions.filter { $0.matches(.pickUp(buzzer: id)) }
            let promise = try #require(pickup.first)
            #expect(pickup.count == 1)
            #expect(!promise.matches(.pickUp(buzzer: 3 - id)))
        }
    }

    @Test("every buzzer comes back when each pickup is fair")
    func holds() async throws {
        let report = try await #check(BuzzerTill.self)
        #expect(report.claims["everyBuzzerComesBack"] == .held)
        // Each buzzer is on the rack, in the kitchen's inbox, on a ticket, in its outbox or buzzing, 5 × 5, and two in
        // the same one of the three queues have two orders.
        #expect(report.distinctStates == 28)
    }

    @Test("a failure names the buzzer that nobody picks up")
    func names() async throws {
        let report = try await #check(ForgetfulTill.self, failing: \.everyBuzzerComesBack)
        #expect(report.violatedId == "2")
        #expect(report.description.hasPrefix("ForgetfulTill violated everyBuzzerComesBack[2]."), "\(report)")
    }
}
