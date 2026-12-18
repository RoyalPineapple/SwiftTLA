import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WithdrawalAccount {
    let shortDebit: Bool
    private(set) var balance = 20

    @Action mutating func withdraw(@In(9...10) amount: Int) throws {
        try require(balance >= amount)
        if shortDebit {
            balance -= 9
        } else {
            balance -= amount
        }
    }

    @Invariant var nonNegativeBalance: Bool { balance >= 0 }
}
