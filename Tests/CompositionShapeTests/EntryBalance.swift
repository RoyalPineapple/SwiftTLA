import SwiftTLA
import SwiftTLAMacros

/// The entry domain is intentionally narrower than the operation's business guard.
@TLAModel
struct EntryBalance {
    private(set) var balance = 5

    @Action mutating func debit(@In(2...4) amount: Int) throws(Refusal) -> Int {
        try #when(amount > 0 && amount <= balance && amount != 3, "amount refused")
        balance -= amount
        return balance
    }

    @Invariant var inBounds: Bool { balance >= 0 && balance <= 5 }
}
