import SwiftTLA
import SwiftTLAMacros
import RelayKit

@TLAModel
struct Inventory {
    @Outputs enum Output: Hashable, Sendable { case notice(Int) }
    let initial: Int
    private(set) var encoded: Int

    init(initial: Int) {
        self.initial = initial
        self.encoded = initial
    }

    @Action mutating func take(@In(1...2) _ amount: Int) throws(Refusal) -> Int {
        let stock = encoded - 3
        try #when(stock >= amount, "unavailable")
        encoded -= amount
        outputs.notice(amount)
        return stock - amount
    }

    @Invariant var nonnegative: Bool { encoded >= 3 }
}

@TLAModel
struct ReserveInventory {
    @Outputs enum Output: Hashable, Sendable { case notice(Int) }
    let initial: Int
    private(set) var encoded: Int

    init(initial: Int) {
        self.initial = initial
        self.encoded = initial
    }

    @Action mutating func take(@In(1...2) _ amount: Int) throws(Refusal) -> Int {
        let remaining = encoded - 7 - amount
        try #when(remaining >= 0, "unavailable")
        encoded = 7 + remaining
        outputs.notice(amount)
        return remaining
    }

    @Invariant var nonnegative: Bool { encoded >= 7 }
}

typealias Stockroom = Courier<Inventory>
typealias ReserveRoom = Courier<ReserveInventory>
