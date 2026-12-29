@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedProcessWitnessTests {
    @Test func ownedCopiesCannotAwaitThroughAProcedureOrForwardedLink() {
        let refusal = SystemMachineError.copiesNotBuilt("checkouts",
            "owned copies whose process awaits an answer on a link their holder gives them")
        #expect(throws: refusal) { _ = try ProcedureCheckoutCopies.Interleaving.initialMachines(copies: ["checkouts": 2]) }
        #expect(throws: refusal) { _ = try ForwardingCheckoutCopies.Interleaving.initialMachines(copies: ["checkouts": 2]) }
    }

    @Test func aProcedureUsesTheDeliveredResult() async throws {
        let report = try await #check(LinkedProcedureWitnessStore.self)
        #expect(report.claims["atomicCompletion"] == .held)
        #expect(report.claims["complete"] == .reached)
        let witness = try #require(report.witnesses["complete"])
        let deliveries = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(deliveries.map(\.sender) == ["checkout", "inventory"])
        #expect(deliveries.map(\.receiver) == ["inventory", "checkout"])
        #expect(deliveries.first?.effect == "reserve")
        #expect(deliveries.last?.arguments == [.bool(true)])
    }

    @Test func anUnusedServiceNeedsNoReplyWire() async throws {
        let report = try await #check(UnusedLinkedWitnessStore.self)
        #expect(report.claims["atomicCompletion"] == .held)
        #expect(report.claims["complete"] == .reached)
        #expect(UnusedLinkedWitnessStore.Interleaving.capacities.count == 3)
        let witness = try #require(report.witnesses["complete"])
        let deliveries = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(deliveries.count == 2)
        #expect(deliveries.allSatisfy { $0.sender != "spare" && $0.receiver != "spare" })
        #expect(deliveries.last?.arguments == [.bool(true)])
    }
}
