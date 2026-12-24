import SwiftTLA
import SwiftTLAMacros

/// A checkout that charges a payment processor it does not control. The processor is a protocol the model declares; the app's gateway
/// answers it, and a check tries both answers.
@TLAModel
struct ServicePayment {
    protocol PaymentProcessor: Sendable {
        func charge(_ cents: Int) async -> Receipt
    }

    enum Receipt: Hashable, Sendable, CaseIterable { case approved, declined }

    @Outputs enum Said: Hashable, Sendable { case paid, declined }

    @Service @Fair var payments: any PaymentProcessor
    private(set) var paying = false
    private(set) var paid = false
    private(set) var declined = false

    @Action mutating func pay() throws {
        try #when(!paying)
        paying = true
        paid = false
        declined = false
    }

    @Process private mutating func settle() async throws {
        while true {
            try await started()
            let receipt = await payments.charge(500)
            try await finish(receipt)
        }
    }

    @Step private mutating func started() throws {
        try #when(paying)
    }

    @Step private mutating func finish(_ receipt: Receipt) {
        paying = false
        if receipt == .approved {
            paid = true
            outputs.paid()
        } else {
            declined = true
            outputs.declined()
        }
    }

    @Invariant var oneAnswer: Bool { !(paid && declined) }
    @Reachable var canBePaid: Bool { paid }
    @Reachable var canBeDeclined: Bool { declined }
    @Eventually var answered: Bool { !paying }
}

/// A door lock that locks itself again a while after it opens. The model starts the timer, so the timer is a service
/// call; the app's gateway waits for real time.
@TLAModel
struct ServiceLock {
    protocol Timer: Sendable {
        func wait(seconds: Int) async
    }

    @Service @Fair var timer: any Timer
    private(set) var locked = true

    @Action mutating func unlock() throws {
        try #when(locked)
        locked = false
    }

    @Process private mutating func relock() async throws {
        while true {
            try await opened()
            await timer.wait(seconds: 5)
            try await close()
        }
    }

    @Step private mutating func opened() throws {
        try #when(!locked)
    }

    @Step private mutating func close() {
        locked = true
    }

    @AlwaysEventually var locksAgain: Bool { locked }
}

/// The same lock without `@Fair`: nothing promises that the timer ever fires.
@TLAModel
struct UnpromisedLock {
    protocol Timer: Sendable {
        func wait(seconds: Int) async
    }

    @Service var timer: any Timer
    private(set) var locked = true

    @Action mutating func unlock() throws {
        try #when(locked)
        locked = false
    }

    @Process private mutating func relock() async throws {
        while true {
            try await opened()
            await timer.wait(seconds: 5)
            try await close()
        }
    }

    @Step private mutating func opened() throws {
        try #when(!locked)
    }

    @Step private mutating func close() {
        locked = true
    }

    @AlwaysEventually var locksAgain: Bool { locked }
}

/// A reply type whose `allCases` lists only `.yes`, written in an extension. Where the SwiftTLAGate plugin runs, the
/// build refuses it at the extension; this target has no gate. The macro writes out the cases the enum declares, so the
/// check still tries `.no`, and a gateway that answers `.no` takes the model only where a check went.
@TLAModel
struct NarrowedReply {
    protocol Oracle: Sendable {
        func ask() async -> Answer
    }

    enum Answer: Hashable, Sendable, CaseIterable { case yes, no }

    @Service @Fair var oracle: any Oracle
    private(set) var heardNo = false

    @Process private mutating func run() async throws {
        let answer = await oracle.ask()
        try await record(answer)
    }

    @Step private mutating func record(_ answer: Answer) {
        heardNo = answer == .no
    }

    @Reachable var canHearNo: Bool { heardNo }
}

extension NarrowedReply.Answer {
    static var allCases: [Self] { [.yes] }
}
