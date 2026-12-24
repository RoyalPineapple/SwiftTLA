import SwiftTLA
import SwiftTLAMacros

/// A checkout whose payment processor can fail with a typed error. The process catches the error and passes it on. A check
/// tries every reply and every error.
@TLAModel
struct FailingPayment {
    protocol PaymentProcessor: Sendable {
        func charge(_ cents: Int) async throws(PaymentError) -> Receipt
    }

    enum Receipt: Hashable, Sendable, CaseIterable { case approved, partial }
    enum PaymentError: Error, Hashable, Sendable, CaseIterable { case declined, timedOut }

    @Outputs enum Said: Hashable, Sendable { case paid, partlyPaid, declined, retrying }

    @Service @Fair var payments: any PaymentProcessor
    private(set) var paying = false
    private(set) var paid = false
    private(set) var partlyPaid = false
    private(set) var declined = false
    private(set) var retries = 0

    @Action mutating func pay() throws {
        try #when(!paying && !paid && !declined)
        paying = true
    }

    @Process private mutating func settle() async throws {
        try await started()
        // The request stands alone in its `do`, so Swift gives the `catch` a `PaymentError`.
        let receipt: Receipt
        do {
            receipt = try await payments.charge(500)
        } catch {
            try await failed(error)
            return
        }
        try await finish(receipt)
    }

    @Step private mutating func started() throws {
        try #when(paying)
    }

    @Step private mutating func finish(_ receipt: Receipt) {
        paying = false
        switch receipt {
        case .approved:
            paid = true
            outputs.paid()
        case .partial:
            partlyPaid = true
            outputs.partlyPaid()
        }
    }

    @Step private mutating func failed(_ error: PaymentError) {
        switch error {
        case .declined:
            paying = false
            declined = true
            outputs.declined()
        case .timedOut:
            retries += 1
            outputs.retrying()
        }
    }

    @Invariant var oneEnd: Bool { !(paid && declined) }
    @Reachable var canBePaid: Bool { paid }
    @Reachable var canBePartlyPaid: Bool { partlyPaid }
    @Reachable var canBeDeclined: Bool { declined }
    @Reachable var canTimeOut: Bool { retries > 0 }
}

/// A refund that replies with nothing and can fail. `refund` ignores the error; `recheck`, a second request sent beside it,
/// reads it.
@TLAModel
struct FailingRefund {
    protocol PaymentProcessor: Sendable {
        func refund() async throws(RefundError)
    }

    enum RefundError: Error, Hashable, Sendable, CaseIterable { case refused, unknownOrder }

    @Service @Fair var payments: any PaymentProcessor
    private(set) var asked = false
    private(set) var refunded = false
    private(set) var refused = false
    private(set) var refusedAgain = false
    private(set) var noOrder = false

    @Action mutating func ask() throws {
        try #when(!asked)
        asked = true
    }

    @Process private mutating func refund() async throws {
        try await waitForAsk()
        do {
            try await payments.refund()
        } catch {
            try await gaveUp()
            return
        }
        try await done()
    }

    @Process private mutating func recheck() async throws {
        try await waitForRecheck()
        do {
            try await payments.refund()
        } catch {
            try await noted(error)
        }
    }

    @Step private mutating func waitForAsk() throws { try #when(asked) }
    @Step private mutating func waitForRecheck() throws { try #when(asked) }
    @Step private mutating func done() { refunded = true }
    @Step private mutating func gaveUp() { refused = true }
    @Step private mutating func noted(_ error: RefundError) {
        switch error {
        case .refused: refusedAgain = true
        case .unknownOrder: noOrder = true
        }
    }

    @Invariant var oneEnd: Bool { !(refunded && refused) }
    @Reachable var canRefund: Bool { refunded }
    @Reachable var canBeRefused: Bool { refused }
    @Reachable var retryCanBeRefused: Bool { refusedAgain }
    @Reachable var retryCanFindNoOrder: Bool { noOrder }
}
