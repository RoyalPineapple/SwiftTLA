@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct ServiceThrowsTests {
    struct Processor: FailingPayment.Services {
        let failure: FailingPayment.PaymentError?
        func charge(_ cents: Int) async throws(FailingPayment.PaymentError) -> FailingPayment.Receipt {
            if let failure { throw failure }
            return .approved
        }
    }

    struct Refunds: FailingRefund.Services {
        let refuses: Bool
        func refund() async throws(FailingRefund.RefundError) {
            if refuses { throw .refused }
        }
    }

    @Test("A check tries every reply and every error of a service that throws")
    func checkTriesEveryError() async throws {
        let report = try await #check(FailingPayment.self)
        #expect(report.claims["oneEnd"] == .held, "\(report)")
        #expect(report.claims["canBePaid"] == .reached, "\(report)")
        #expect(report.claims["canBeDeclined"] == .reached, "\(report)")
        #expect(report.claims["canTimeOut"] == .reached, "\(report)")
    }

    @Test("A catch that does not read the error goes on without it")
    func catchWithoutError() async throws {
        let report = try await #check(FailingRefund.self)
        #expect(report.claims["oneEnd"] == .held, "\(report)")
        #expect(report.claims["canRefund"] == .reached, "\(report)")
        #expect(report.claims["canBeRefused"] == .reached, "\(report)")
    }

    @Test("On an actor the error the gateway threw goes into the catch", arguments: [nil, .declined] as [FailingPayment.PaymentError?])
    func actorCatchesTheGatewayError(failure: FailingPayment.PaymentError?) async throws {
        let (said, outputs) = AsyncStream<FailingPayment.Said>.makeStream()
        let actor = try await FailingPayment.Machine.Actor(services: Processor(failure: failure)) { output, _, _ in
            outputs.yield(output)
        }
        try await actor.send(.pay)
        var iterator = said.makeAsyncIterator()
        #expect(await iterator.next() == (failure == nil ? .paid : .declined))
        let model = try await actor.model
        #expect(model.paid == (failure == nil) && model.declined == (failure != nil))
    }

    @Test("On an actor a reply of nothing that fails goes into the catch", arguments: [false, true])
    func actorRefund(refuses: Bool) async throws {
        let actor = try await FailingRefund.Machine.Actor(services: Refunds(refuses: refuses))
        try await actor.send(.ask)
        var model = try await actor.model
        for _ in 0..<1_000 where !(model.refunded || model.refused) {
            await Task.yield()
            model = try await actor.model
        }
        #expect(model.refunded == !refuses && model.refused == refuses)
    }
}
