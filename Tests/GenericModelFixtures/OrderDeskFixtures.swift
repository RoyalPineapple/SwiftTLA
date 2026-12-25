import SwiftTLA
import SwiftTLAMacros

/// A desk that queues orders in a mailbox of two and serves them in the order they came.
@TLAModel
struct OrderDesk {
    /// A dish the desk takes. Two are enough to tell orders apart.
    enum Dish: String, TLAKey, CaseIterable {
        case soup, salad
    }

    @Owned private(set) var orders = Mailbox<Dish>(capacity: 2)
    private(set) var served: [Dish] = []

    @Action mutating func order(_ dish: Dish) throws {
        try orders.put(dish)
    }

    @Action mutating func serve() throws {
        try #when(!orders.messages.isEmpty && served.count < 3)
        let dish = orders.messages[0]
        try orders.take()
        served.append(dish)
    }
}
