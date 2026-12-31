@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

struct LinkedProcessWitnessTests {
    @Test func ownedCopiesAwaitThroughAProcedureOrForwardedLink() throws {
        func complete<Spec: SystemSpecification>(_ start: SystemSnapshot<Spec>, open: Spec.Action) throws -> Spec.Model {
            var machine = start
            _ = try machine.takeObserved(open)
            for _ in 0..<20 {
                let enabled = try (1...machine.layout.count).flatMap { try machine.insideStep($0) }
                if enabled.isEmpty { break }
                try #require(enabled.count == 1)
                _ = try machine.takeObserved(enabled[0].action)
            }
            return try machine._systemModel()
        }

        let direct = try #require(try _CheckedSubject<ProcedureCheckoutCopies>.initialMachines(copies: ["checkouts": 2]).first)
        let id = MemberID<LinkedProcedureCheckout>(number: 2)
        let first = try complete(direct, open: .open(id: id))
        #expect(first.checkouts[id]?.answered == true)
        #expect(first.checkouts[id]?.reserved == true)
        let forwarded = try #require(try _CheckedSubject<ForwardingCheckoutCopies>.initialMachines(copies: ["checkouts": 2]).first)
        let other = MemberID<ForwardingCheckout>(number: 2)
        let second = try complete(forwarded, open: .open(id: other))
        #expect(second.checkouts[other]?.checkout.answered == true)
        #expect(second.checkouts[other]?.checkout.reserved == true)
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
        #expect(_CheckedSubject<UnusedLinkedWitnessStore>.capacities.count == 3)
        let witness = try #require(report.witnesses["complete"])
        let deliveries = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(deliveries.count == 2)
        #expect(deliveries.allSatisfy { $0.sender != "spare" && $0.receiver != "spare" })
        #expect(deliveries.last?.arguments == [.bool(true)])
    }
}
