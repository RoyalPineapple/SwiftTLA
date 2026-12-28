import SwiftTLA
import SwiftTLAMacros
import RelayKit

typealias OrderQueue = FIFO<Bool>

/// The two queue values encode soup and salad respectively. Keeping the served
/// sequence in order makes every dispatch observable in the concrete graph.
@TLAModel
struct OrderDesk {
    enum Dish: String, CaseIterable, Hashable, Sendable {
        case soup, salad
    }

    @Owned private(set) var orders = OrderQueue(capacity: 2)
    private(set) var served: [Dish] = []

    @Action mutating func order(_ dish: Dish) throws(Refusal) {
        try #when(orders.hasRoom(for: 1), "full")
        orders.append(dish == .salad)
    }

    @Action mutating func serve() throws(Refusal) {
        try #when(served.count < 3, "three dishes served")
        let salad = try orders.current()
        orders.removeFirst()
        if salad {
            served.append(.salad)
        } else {
            served.append(.soup)
        }
    }
}
