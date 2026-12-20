import SwiftTLA
import SwiftTLAMacros

@Effects enum Parcel: Sendable {
    case send(items: [Int])
    case finish
}

@TLAModel(effects: Parcel.self)
struct ParcelSender {
    private(set) var sent = false

    @Action mutating func send(reverse: Bool) throws {
        try #when(!sent)
        let items = reverse ? [2, 1] : [1, 2]
        effects.send(items: items)
        sent = true
    }
}

@Effects enum Shipment: Sendable {
    case dispatched(batch: BatchSender.Batch)
}

@TLAModel(effects: Shipment.self)
struct BatchSender {
    struct Batch: Hashable, Sendable {
        let items: [Int]
    }

    private(set) var sent = false

    @Action mutating func send(reverse: Bool) throws {
        try #when(!sent)
        let items = reverse ? [2, 1] : [1, 2]
        let batch = Batch(items: items)
        effects.dispatched(batch: batch)
        sent = true
    }
}

@Effects enum CollectionsOutput: Sendable {
    case share(members: Set<Int>, words: [Int: String], packet: CollectionsSender.Packet, status: CollectionsSender.Status?)
    case done
}

@TLAModel(effects: CollectionsOutput.self)
struct CollectionsSender {
    enum Packet: Hashable, Sendable {
        case data(items: [Int])
        case empty
    }
    enum Status: String, NoneEncodedOptionalElement, Sendable { case ready }

    private(set) var members: Set<Int> = [2, 1]
    private(set) var words: [Int: String] = [1: "one", 2: "two"]
    private(set) var packet: Packet = .data(items: [1, 1, 2])
    private(set) var status: Status? = nil

    @Action mutating func share() {
        effects.share(members: members, words: words, packet: packet, status: status)
        packet = .empty
        effects.done()
    }
}

@Effects enum EmptyOutput: Sendable {
    case empty(items: [Int], names: [Int: String], status: EmptySender.Status?)
}

@TLAModel(effects: EmptyOutput.self)
struct EmptySender {
    enum Status: String, NoneEncodedOptionalElement, Sendable { case ready }
    private(set) var sent = false

    @Action mutating func begin() {
        effects.empty(items: [], names: [:], status: nil)
        sent = true
    }
}
