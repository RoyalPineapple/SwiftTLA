import SwiftTLA
import SwiftTLAMacros
import SwiftTLADelivery

@TLAModel
struct DeliveryInventory {
    @Outputs enum Output: Hashable, Sendable { case notice(Int) }

    let initial: Int
    private(set) var stock: Int

    init(initial: Int) {
        self.initial = initial
        stock = initial
    }

    @Action mutating func take(@In(0...2) _ amount: Int) throws(Refusal) -> Int {
        try #when(stock >= amount, "unavailable")
        if amount > 0 {
            stock -= amount
            outputs.notice(amount)
            outputs.notice(stock)
        }
        return stock
    }

    @Invariant var nonnegative: Bool { stock >= 0 }
}

typealias InventoryDriver = Driver<DeliveryInventory>
