@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct ServiceThrowsTests {
    @Test("A check tries every reply and every error of a service that throws")
    func checkTriesEveryError() async throws {
        let report = try await #check(FailingPayment.self)
        #expect(report.claims["oneEnd"] == .held, "\(report)")
        #expect(report.claims["canBePaid"] == .reached, "\(report)")
        #expect(report.claims["canBePartlyPaid"] == .reached, "\(report)")
        #expect(report.claims["canBeDeclined"] == .reached, "\(report)")
        #expect(report.claims["canTimeOut"] == .reached, "\(report)")
    }

    @Test("A reply of nothing that fails: a catch that ignores the error, and one that reads every case")
    func replyOfNothing() async throws {
        let report = try await #check(FailingRefund.self)
        #expect(report.claims["oneEnd"] == .held, "\(report)")
        #expect(report.claims["canRefund"] == .reached, "\(report)")
        #expect(report.claims["canBeRefused"] == .reached, "\(report)")
        #expect(report.claims["retryCanBeRefused"] == .reached, "\(report)")
        #expect(report.claims["retryCanFindNoOrder"] == .reached, "\(report)")
    }

    @Test("On an actor the reply or the error the gateway gave goes on", arguments: [nil, .declined, .timedOut] as [FailingPayment.PaymentError?])
    func actorTakesTheGatewayOutcome(failure: FailingPayment.PaymentError?) async throws {
        let (said, outputs) = AsyncStream<FailingPayment.Said>.makeStream()
        let actor = try await FailingPayment.Machine.Actor(services: ServiceThrowsGateways.Processor(failure: failure)) { output, _, _ in
            outputs.yield(output)
        }
        try await actor.send(.pay)
        var iterator = said.makeAsyncIterator()
        let first = await iterator.next()
        #expect(failure != nil || first == .partlyPaid)
        #expect(failure != .declined || first == .declined)
        #expect(failure != .timedOut || first == .retrying)
        let model = try await actor.model
        #expect(model.partlyPaid == (failure == nil) && !model.paid)
        #expect(model.declined == (failure == .declined) && model.retries == (failure == .timedOut ? 1 : 0))
    }

    @Test("On an actor a reply of nothing that fails goes into the catch, with the error the gateway threw",
          arguments: [nil, .refused, .unknownOrder] as [FailingRefund.RefundError?])
    func actorRefund(failure: FailingRefund.RefundError?) async throws {
        let actor = try await FailingRefund.Machine.Actor(services: ServiceThrowsGateways.Refunds(failure: failure))
        try await actor.send(.ask)
        var model = try await actor.model
        for _ in 0..<1_000 where !(model.refunded || model.refusedAgain || model.noOrder) {
            await Task.yield()
            model = try await actor.model
        }
        #expect(model.refunded == (failure == nil) && model.refused == (failure != nil))
        #expect(model.refusedAgain == (failure == .refused) && model.noOrder == (failure == .unknownOrder))
    }
}
