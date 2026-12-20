import SwiftTLA
import SwiftTLAMacros

@Outputs enum Parcel: Sendable {
    case send(items: [Int])
    case finish
}

@TLAModel(outputs: Parcel.self)
struct ParcelSender {
    private(set) var sent = false

    @Action mutating func send(reverse: Bool) throws {
        try #when(!sent)
        let items = reverse ? [2, 1] : [1, 2]
        outputs.send(items: items)
        sent = true
    }
}

@Outputs enum Shipment: Sendable {
    case dispatched(batch: BatchSender.Batch)
}

@TLAModel(outputs: Shipment.self)
struct BatchSender {
    struct Batch: Hashable, Sendable {
        let items: [Int]
    }

    private(set) var sent = false

    @Action mutating func send(reverse: Bool) throws {
        try #when(!sent)
        let items = reverse ? [2, 1] : [1, 2]
        let batch = Batch(items: items)
        outputs.dispatched(batch: batch)
        sent = true
    }
}

@Outputs enum CollectionsOutput: Sendable {
    case share(members: Set<Int>, words: [Int: String], packet: CollectionsSender.Packet, status: CollectionsSender.Status?)
    case done
}

@TLAModel(outputs: CollectionsOutput.self)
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
        outputs.share(members: members, words: words, packet: packet, status: status)
        packet = .empty
        outputs.done()
    }
}

@Outputs enum EmptyOutput: Sendable {
    case empty(items: [Int], names: [Int: String], status: EmptySender.Status?)
}

@TLAModel(outputs: EmptyOutput.self)
struct EmptySender {
    enum Status: String, NoneEncodedOptionalElement, Sendable { case ready }
    private(set) var sent = false

    @Action mutating func begin() {
        outputs.empty(items: [], names: [:], status: nil)
        sent = true
    }
}

/// Records the pair it is given: one of the two orders of 1 and 2.
@TLAModel
struct PairReceiver {
    private(set) var received: [Int] = []

    @Action mutating func record(@In(Set<[Int]>([[1, 2], [2, 1]])) items: [Int]) {
        received = items
    }
}

/// The parcel's items reach an owned receiver inside the step that sends them.
@TLAModel
struct OwnedParcelQueue {
    @Owned private(set) var sender = ParcelSender()
    @Owned private(set) var receiver = PairReceiver()

    @Action mutating func send(reverse: Bool) throws {
        try sender.send(reverse: reverse)
    }

    @Outputs(of: \Self.sender)
    private mutating func senderSaid(_ output: Parcel) {
        switch output {
        case .send(let items): receiver.record(items: items)
        case .finish: break
        }
    }
}

/// The parcel's items wait in the linked receiver's inbox (capacity 1) until it takes them, in a step of its own.
@TLAModel
struct LinkedParcelQueue {
    @Owned private(set) var sender = ParcelSender()
    @Linked var receiver = PairReceiver()

    @Action mutating func send(reverse: Bool) throws {
        try sender.send(reverse: reverse)
    }

    @Outputs(of: \Self.sender)
    private mutating func senderSaid(_ output: Parcel) throws {
        switch output {
        case .send(let items): try $receiver.send(.record(items: items))
        case .finish: break
        }
    }
}
