@testable import CheckFixtures
import SwiftTLA

/// The gateways the actor tests start the models with.
enum ServiceThrowsGateways {
    /// Replies `.partial` and throws `.timedOut`: neither is the first case, so a runtime that kept a stand-in in place of
    /// what the gateway gave would show.
    struct Processor: FailingPayment.Services {
        let failure: FailingPayment.PaymentError?
        func charge(_ cents: Int) async throws(FailingPayment.PaymentError) -> FailingPayment.Receipt {
            if let failure { throw failure }
            return .partial
        }
    }

    struct Refunds: FailingRefund.Services {
        let failure: FailingRefund.RefundError?
        func refund() async throws(FailingRefund.RefundError) {
            if let failure { throw failure }
        }
    }
}
