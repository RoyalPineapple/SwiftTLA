import SwiftTLA
import SwiftTLAMacros
import SplitShared

// A teller and the vault behind the counter, small enough to check in full: two customers, three amounts, a vault
// that starts with two tens and one twenty and is never refilled, doors that hold one message.
// The teller never sees the vault's notes: it only hears `paid` or `refused`.

/// The vault. It keeps its notes to itself and answers each withdrawal slip in the order it got them.
@TLAModel
struct Vault {
    @Outputs
    enum Answer: Hashable, Sendable {
        case paid(customer: Customer, amount: Amount)
        case refused(customer: Customer)
    }

    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let customer: Customer
        let amount: Amount
    }

    private(set) var pending: [Slip] = []
    private(set) var tens = 2
    private(set) var twenties = 1

    @Action mutating func withdraw(customer: Customer, amount: Amount) throws {
        try #when(!pending.contains { slip in slip.customer == customer })
        pending.append(Slip(customer: customer, amount: amount))
    }

    @Process private static func countOut() async throws {
        while true {
            try await payNext()
        }
    }

    @Step private mutating func payNext() throws {
        try #when(!pending.isEmpty)
        let slip = pending[0]
        switch slip.amount {
        case .ten:
            if tens >= 1 {
                tens -= 1
                outputs.paid(customer: slip.customer, amount: slip.amount)
            } else {
                outputs.refused(customer: slip.customer)
            }
        case .twenty:
            if twenties >= 1 {
                twenties -= 1
                outputs.paid(customer: slip.customer, amount: slip.amount)
            } else if tens >= 2 {
                tens -= 2
                outputs.paid(customer: slip.customer, amount: slip.amount)
            } else {
                outputs.refused(customer: slip.customer)
            }
        case .thirty:
            if twenties >= 1 && tens >= 1 {
                twenties -= 1
                tens -= 1
                outputs.paid(customer: slip.customer, amount: slip.amount)
            } else if tens >= 3 {
                tens -= 3
                outputs.paid(customer: slip.customer, amount: slip.amount)
            } else {
                outputs.refused(customer: slip.customer)
            }
        }
        pending.remove(at: 0)
    }

    @Invariant var notesNeverNegative: Bool {
        tens >= 0 && twenties >= 0
    }

    @AlwaysEventually var everySlipIsAnswered: TotalMap<Customer, Bool> {
        TotalMap { customer in !pending.contains { slip in slip.customer == customer } }
    }
}

@TLAModel
struct Teller {
    @Outputs
    enum Output: Hashable, Sendable {
        case cash(customer: Customer, amount: Amount)
        case sorry(customer: Customer)
    }

    struct Handout: Hashable, Sendable, FormalCollectionElement {
        let customer: Customer
        let asked: Amount
        let got: Amount
    }

    @Linked(capacity: 1) var vault = Vault()

    private(set) var waiting: Set<Customer> = []
    private(set) var asked: TotalMap<Customer, Amount> = TotalMap(repeating: .ten)
    private(set) var counter: Set<Handout> = []
    private(set) var paidOnce = false
    private(set) var refusedBeforeAnyPayment = false

    @Action mutating func ask(_ customer: Customer, amount: Amount) throws {
        try #when(!waiting.contains(customer) && !counter.contains { handout in handout.customer == customer })
        waiting.insert(customer)
        asked[customer] = amount
        try $vault.send(.withdraw(customer: customer, amount: amount))
    }

    @Fair(.each) @Action mutating func collect(_ customer: Customer) throws {
        try #when(counter.contains { handout in handout.customer == customer })
        counter = counter.filter { handout in handout.customer != customer }
    }

    @Outputs(of: \Self.$vault)
    private mutating func vaultSaid(_ answer: Vault.Answer) {
        switch answer {
        case .paid(let customer, let amount):
            waiting.remove(customer)
            paidOnce = true
            counter.insert(Handout(customer: customer, asked: asked[customer], got: amount))
            outputs.cash(customer: customer, amount: amount)
        case .refused(let customer):
            if !paidOnce {
                refusedBeforeAnyPayment = true
            }
            waiting.remove(customer)
            outputs.sorry(customer: customer)
        }
    }

    /// The vault starts with two tens and a twenty, so the first slip it answers is always paid.
    @Invariant var firstAnswerIsPaid: Bool {
        !refusedBeforeAnyPayment
    }

    @Invariant var rightAmount: Bool {
        counter.allSatisfy { handout in handout.got == handout.asked }
    }

    @Invariant var waitingOrServed: Bool {
        Customer.allCases.allSatisfy { customer in
            !(waiting.contains(customer) && counter.contains { handout in handout.customer == customer })
        }
    }

    @AlwaysEventually var everyCustomerLeaves: TotalMap<Customer, Bool> {
        TotalMap { customer in
            !waiting.contains(customer) && !counter.contains { handout in handout.customer == customer }
        }
    }
}
