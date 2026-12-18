import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WithdrawalAccount {
    let shortDebit: Bool
    private(set) var balance = 20

    @Action("withdraw") mutating func withdraw(@In(9...10) amount: Int) throws {
        try require(balance >= amount)
        if shortDebit {
            balance -= 9
        } else {
            balance -= amount
        }
    }

    @Invariant("nonNegativeBalance") var nonNegativeBalance: Bool { balance >= 0 }
}
