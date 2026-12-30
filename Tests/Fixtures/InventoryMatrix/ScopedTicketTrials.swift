import SwiftTLA
import SwiftTLAMacros
import RelayKit

// The two client roots bind the real imported holder. Only submit is external.
// The sentinel quantity is zero exactly until the first accepted post. A caller
// cannot mask a missing edge by posting again or immediately draining the box.
@TLAModel
struct ScopedTicketTrial {
    let stock: Int
    let capacity: Int
    let proposal: Int
    @Owned private(set) var room: Stockroom
    private(set) var quantity = 0
    private(set) var address: Int? = nil

    init(stock: Int, capacity: Int, proposal: Int) {
        self.stock = stock
        self.capacity = capacity
        self.proposal = proposal
        room = Stockroom(receiver: Inventory(initial: stock + 3), inbox: .init(capacity: 1),
            outbox: .init(capacity: capacity), offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 0, 1, 2])
    }

    @Action mutating func submit(@In(1...2) _ amount: Int, @In([nil, 0, 1, 2]) ticket: Int?) throws(Refusal) {
        try #when(quantity == 0, "already submitted")
        try #when((proposal == 1 && amount == 1 && ticket == nil)
            || (proposal == 2 && amount == 1 && ticket == 1)
            || (proposal == 3 && amount == 1 && ticket == 2)
            || (proposal == 4 && amount == 2 && ticket == nil)
            || (proposal == 5 && amount == 2 && ticket == 1)
            || (proposal == 6 && amount == 2 && ticket == 2), "different proposal")
        try room.post(.take(amount: amount), ticket: ticket)
        quantity = amount
        address = ticket
    }

    @Invariant var startAndHead: Bool {
        room.inbox.capacity == 1 && room.outbox.capacity == capacity
            && room.receiver.initial == 3 + stock
            && (quantity != 0 || (room.inbox.pending.isEmpty && room.outbox.pending.isEmpty && address == nil))
            && (room.inbox.pending.isEmpty || (room.inbox.pending.count == 1
                && room.inbox.pending[0].ticket == address && matches(room.inbox.pending[0].input)))
            && address != 0
    }

    private func matches(_ input: Inventory.Input) -> Bool {
        switch input { case .take(let amount): amount == quantity }
    }

    // Demand is specified in the contract independently of the receiver's computed reservation.
    @Invariant var deliveryEnabled: Bool {
        isEnabled(.action(.deliver)) == (quantity > 0 && room.inbox.pending.count == 1
            && stock >= quantity && (address == nil || capacity >= 2))
    }

    @Invariant var exactState: Bool {
        quantity == 0 || !room.inbox.pending.isEmpty
            ? room.receiver.encoded == 3 + stock && room.outbox.pending.isEmpty
            : room.receiver.encoded == 3 + stock - quantity
                && room.outbox.pending.count == (address == nil ? 1 : 2)
                && firstIsNotice(room.outbox.pending[0])
                && (address == nil || secondIsAnswer(room.outbox.pending[1]))
    }

    private func firstIsNotice(_ item: Stockroom.Publication) -> Bool {
        switch item {
        case .event(.notice(let amount)): amount == quantity
        case .reply: false
        }
    }

    private func secondIsAnswer(_ item: Stockroom.Publication) -> Bool {
        switch item {
        case .event: false
        case .reply(let ticket, .take(let remainder)): ticket == address && remainder == stock - quantity
        }
    }

    @Invariant var takesOnlyTheHead: Bool {
        previous.quantity == 0
            ? quantity > 0 && previous.room.inbox.pending.isEmpty
                && room.inbox.pending.count == 1 && room.outbox.pending.isEmpty
                && room.receiver.encoded == previous.room.receiver.encoded
            : previous.room.inbox.pending.count == 1 && previous.room.outbox.pending.isEmpty
                && quantity == previous.quantity && address == previous.address
                && previous.room.inbox.pending[0].ticket == address
                && matches(previous.room.inbox.pending[0].input)
                && room.inbox.pending.isEmpty
                && room.receiver.encoded == previous.room.receiver.encoded - quantity
                && room.outbox.pending.count == (address == nil ? 1 : 2)
                && firstIsNotice(room.outbox.pending[0])
                && (address == nil || secondIsAnswer(room.outbox.pending[1]))
    }

    @Reachable var posted1None: Bool {
        quantity == 1 && address == nil && room.inbox.pending.count == 1
    }
    @Reachable var delivered1None: Bool {
        quantity == 1 && address == nil && room.inbox.pending.isEmpty
    }
    @Reachable var posted1A: Bool {
        quantity == 1 && address == 1 && room.inbox.pending.count == 1
    }
    @Reachable var delivered1A: Bool {
        quantity == 1 && address == 1 && room.inbox.pending.isEmpty
    }
    @Reachable var posted1B: Bool {
        quantity == 1 && address == 2 && room.inbox.pending.count == 1
    }
    @Reachable var delivered1B: Bool {
        quantity == 1 && address == 2 && room.inbox.pending.isEmpty
    }
    @Reachable var posted2None: Bool {
        quantity == 2 && address == nil && room.inbox.pending.count == 1
    }
    @Reachable var delivered2None: Bool {
        quantity == 2 && address == nil && room.inbox.pending.isEmpty
    }
    @Reachable var posted2A: Bool {
        quantity == 2 && address == 1 && room.inbox.pending.count == 1
    }
    @Reachable var delivered2A: Bool {
        quantity == 2 && address == 1 && room.inbox.pending.isEmpty
    }
    @Reachable var posted2B: Bool {
        quantity == 2 && address == 2 && room.inbox.pending.count == 1
    }
    @Reachable var delivered2B: Bool {
        quantity == 2 && address == 2 && room.inbox.pending.isEmpty
    }
}

@TLAModel
struct ScopedReserveTicketTrial {
    let stock: Int
    let capacity: Int
    let proposal: Int
    @Owned private(set) var room: ReserveRoom
    private(set) var quantity = 0
    private(set) var address: Int? = nil

    init(stock: Int, capacity: Int, proposal: Int) {
        self.stock = stock
        self.capacity = capacity
        self.proposal = proposal
        room = ReserveRoom(receiver: ReserveInventory(initial: stock + 7), inbox: .init(capacity: 1),
            outbox: .init(capacity: capacity), offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 0, 1, 2])
    }

    @Action mutating func submit(@In(1...2) _ amount: Int, @In([nil, 0, 1, 2]) ticket: Int?) throws(Refusal) {
        try #when(quantity == 0, "already submitted")
        try #when((proposal == 1 && amount == 1 && ticket == nil)
            || (proposal == 2 && amount == 1 && ticket == 1)
            || (proposal == 3 && amount == 1 && ticket == 2)
            || (proposal == 4 && amount == 2 && ticket == nil)
            || (proposal == 5 && amount == 2 && ticket == 1)
            || (proposal == 6 && amount == 2 && ticket == 2), "different proposal")
        try room.post(.take(amount: amount), ticket: ticket)
        quantity = amount
        address = ticket
    }

    @Invariant var startAndHead: Bool {
        room.inbox.capacity == 1 && room.outbox.capacity == capacity
            && room.receiver.initial == 7 + stock
            && (quantity != 0 || (room.inbox.pending.isEmpty && room.outbox.pending.isEmpty && address == nil))
            && (room.inbox.pending.isEmpty || (room.inbox.pending.count == 1
                && room.inbox.pending[0].ticket == address && matches(room.inbox.pending[0].input)))
            && address != 0
    }

    private func matches(_ input: ReserveInventory.Input) -> Bool {
        switch input { case .take(let amount): amount == quantity }
    }

    // Demand is specified in the contract independently of the receiver's computed reservation.
    @Invariant var deliveryEnabled: Bool {
        isEnabled(.action(.deliver)) == (quantity > 0 && room.inbox.pending.count == 1
            && stock >= quantity && (address == nil || capacity >= 2))
    }

    @Invariant var exactState: Bool {
        quantity == 0 || !room.inbox.pending.isEmpty
            ? room.receiver.encoded == 7 + stock && room.outbox.pending.isEmpty
            : room.receiver.encoded == 7 + stock - quantity
                && room.outbox.pending.count == (address == nil ? 1 : 2)
                && firstIsNotice(room.outbox.pending[0])
                && (address == nil || secondIsAnswer(room.outbox.pending[1]))
    }

    private func firstIsNotice(_ item: ReserveRoom.Publication) -> Bool {
        switch item {
        case .event(.notice(let amount)): amount == quantity
        case .reply: false
        }
    }

    private func secondIsAnswer(_ item: ReserveRoom.Publication) -> Bool {
        switch item {
        case .event: false
        case .reply(let ticket, .take(let remainder)): ticket == address && remainder == stock - quantity
        }
    }

    @Invariant var takesOnlyTheHead: Bool {
        previous.quantity == 0
            ? quantity > 0 && previous.room.inbox.pending.isEmpty
                && room.inbox.pending.count == 1 && room.outbox.pending.isEmpty
                && room.receiver.encoded == previous.room.receiver.encoded
            : previous.room.inbox.pending.count == 1 && previous.room.outbox.pending.isEmpty
                && quantity == previous.quantity && address == previous.address
                && previous.room.inbox.pending[0].ticket == address
                && matches(previous.room.inbox.pending[0].input)
                && room.inbox.pending.isEmpty
                && room.receiver.encoded == previous.room.receiver.encoded - quantity
                && room.outbox.pending.count == (address == nil ? 1 : 2)
                && firstIsNotice(room.outbox.pending[0])
                && (address == nil || secondIsAnswer(room.outbox.pending[1]))
    }

    @Reachable var posted1None: Bool {
        quantity == 1 && address == nil && room.inbox.pending.count == 1
    }
    @Reachable var delivered1None: Bool {
        quantity == 1 && address == nil && room.inbox.pending.isEmpty
    }
    @Reachable var posted1A: Bool {
        quantity == 1 && address == 1 && room.inbox.pending.count == 1
    }
    @Reachable var delivered1A: Bool {
        quantity == 1 && address == 1 && room.inbox.pending.isEmpty
    }
    @Reachable var posted1B: Bool {
        quantity == 1 && address == 2 && room.inbox.pending.count == 1
    }
    @Reachable var delivered1B: Bool {
        quantity == 1 && address == 2 && room.inbox.pending.isEmpty
    }
    @Reachable var posted2None: Bool {
        quantity == 2 && address == nil && room.inbox.pending.count == 1
    }
    @Reachable var delivered2None: Bool {
        quantity == 2 && address == nil && room.inbox.pending.isEmpty
    }
    @Reachable var posted2A: Bool {
        quantity == 2 && address == 1 && room.inbox.pending.count == 1
    }
    @Reachable var delivered2A: Bool {
        quantity == 2 && address == 1 && room.inbox.pending.isEmpty
    }
    @Reachable var posted2B: Bool {
        quantity == 2 && address == 2 && room.inbox.pending.count == 1
    }
    @Reachable var delivered2B: Bool {
        quantity == 2 && address == 2 && room.inbox.pending.isEmpty
    }
}
