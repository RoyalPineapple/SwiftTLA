import SwiftTLA
import SwiftTLAMacros
import SwiftTLADelivery

/// Equal initial stock says nothing about endpoint identity. Only the addressed
/// reply is published for this request. The event type stays visible in the
/// concrete driver's publication just as it does for an active receiver.
@TLAModel
struct UnitStock {
    @Outputs enum Output: Hashable, Sendable { case audit }
    private(set) var stock = 1

    @Action mutating func take() -> Int {
        let granted = stock
        stock = 0
        return granted
    }
}

typealias StockDriver = Driver<UnitStock>

/// Explicit composition from Lowering.tla. Each client owns one continuation.
/// The address names the waiting site, never the selected service.
@TLAModel
struct SharedDesk {
    let capacity: Int
    @Owned private(set) var desk: StockDriver
    private(set) var first = 0
    private(set) var second = 0

    init(capacity: Int) {
        self.capacity = capacity
        desk = StockDriver(receiver: UnitStock(), inbox: .init(capacity: capacity),
            outbox: .init(capacity: 1), offers: [.take], tickets: [1, 2])
    }

    @Action mutating func postFirst() throws(Refusal) {
        try #when(first == 0, "first already posted")
        try desk.post(.take, ticket: 1)
        first = 1
    }

    @Action mutating func postSecond() throws(Refusal) {
        try #when(second == 0, "second already posted")
        try desk.post(.take, ticket: 2)
        second = 1
    }

    @Action mutating func accept() throws(Refusal) {
        let publication = try desk.drain()
        switch publication {
        case .reply(let ticket, .take(let granted)):
            if ticket == 1 {
                first = 2 + granted
            } else {
                second = 2 + granted
            }
        case .event: assert(false)
        }
    }

    @Invariant var oneWinner: Bool { first != 3 || second != 3 }
    @Reachable var firstWins: Bool { first == 3 && second == 2 }
    @Reachable var secondWins: Bool { first == 2 && second == 3 }
}

@TLAModel
struct SeparateDesks {
    let capacity: Int
    @Owned private(set) var left: StockDriver
    @Owned private(set) var right: StockDriver
    private(set) var first = 0
    private(set) var second = 0

    init(capacity: Int) {
        self.capacity = capacity
        left = StockDriver(receiver: UnitStock(), inbox: .init(capacity: capacity),
            outbox: .init(capacity: 1), offers: [.take], tickets: [1])
        right = StockDriver(receiver: UnitStock(), inbox: .init(capacity: capacity),
            outbox: .init(capacity: 1), offers: [.take], tickets: [2])
    }

    @Action mutating func postFirst() throws(Refusal) {
        try #when(first == 0, "first already posted")
        try left.post(.take, ticket: 1)
        first = 1
    }

    @Action mutating func postSecond() throws(Refusal) {
        try #when(second == 0, "second already posted")
        try right.post(.take, ticket: 2)
        second = 1
    }

    @Action mutating func acceptLeft() throws(Refusal) {
        let publication = try left.drain()
        switch publication {
        case .reply(let ticket, .take(let granted)):
            assert(ticket == 1)
            first = 2 + granted
        case .event: assert(false)
        }
    }

    @Action mutating func acceptRight() throws(Refusal) {
        let publication = try right.drain()
        switch publication {
        case .reply(let ticket, .take(let granted)):
            assert(ticket == 2)
            second = 2 + granted
        case .event: assert(false)
        }
    }

    @Invariant var noDenials: Bool { first != 2 && second != 2 }
    @Reachable var bothWin: Bool { first == 3 && second == 3 }
}
