import SwiftTLA
import SwiftTLAMacros
import SwiftTLADelivery

typealias DeliveryQueue = SwiftTLADelivery.Mailbox<Int>

/// Two logical sends reach the same typed FIFO (shared), one returns to
/// the source (head) and one reaches an independent FIFO (other).
@TLAModel
struct DeliveryRoom {
    let capacity: Int
    @Owned private(set) var head: DeliveryQueue
    @Owned private(set) var shared: DeliveryQueue
    @Owned private(set) var other: DeliveryQueue
    @Owned private(set) var publications: DeliveryQueue
    private(set) var completed = false

    init(capacity: Int) {
        self.capacity = capacity
        head = DeliveryQueue(capacity: 1)
        shared = DeliveryQueue(capacity: capacity)
        other = DeliveryQueue(capacity: 1)
        publications = DeliveryQueue(capacity: 2)
    }

    @Action mutating func prepare(@In(1...4) _ slot: Int) throws(Refusal) {
        try #when(!completed)
        if slot == 1 {
            try #when(head.hasRoom(for: 1))
            head.append(8)
        } else if slot == 2 {
            try #when(shared.hasRoom(for: 1))
            shared.append(8)
        } else if slot == 3 {
            try #when(other.hasRoom(for: 1))
            other.append(8)
        } else {
            try #when(publications.hasRoom(for: 1))
            publications.append(9)
        }
    }

    @Action mutating func either() throws {
        try #when(!completed && !head.pending.isEmpty)
        try #when(shared.hasRoom(for: Self._swiftTLAWrites(.either, to: \Self.shared.pending)))
        try #when(publications.hasRoom(for: Self._swiftTLAWrites(.either, to: \Self.publications.pending)))
        head.removeFirst()
        if try #oneOf([true, false]) {
            shared.append(1)
        } else {
            shared.append(2)
        }
        publications.append(5)
        completed = true
    }

    @Action mutating func both() throws {
        try #when(!completed && !head.pending.isEmpty)
        try #when(shared.hasRoom(for: Self._swiftTLAWrites(.both, to: \Self.shared.pending)))
        try #when(publications.hasRoom(for: Self._swiftTLAWrites(.both, to: \Self.publications.pending)))
        head.removeFirst()
        shared.append(1)
        shared.append(2)
        publications.append(5)
        completed = true
    }

    @Action mutating func optionalPair() throws {
        try #when(!completed && !head.pending.isEmpty)
        try #when(shared.hasRoom(for: Self._swiftTLAWrites(.optionalPair, to: \Self.shared.pending)))
        try #when(publications.hasRoom(for: Self._swiftTLAWrites(.optionalPair, to: \Self.publications.pending)))
        head.removeFirst()
        if try #oneOf([true, false]) {
            shared.append(2)
            shared.append(1)
            publications.append(7)
        }
        publications.append(5)
        completed = true
    }

    @Action mutating func loop() throws {
        try #when(!completed && !head.pending.isEmpty)
        try #when(head.hasRoom(for: Self._swiftTLAWrites(.loop, to: \Self.head.pending)))
        try #when(publications.hasRoom(for: Self._swiftTLAWrites(.loop, to: \Self.publications.pending)))
        head.removeFirst()
        head.append(3)
        publications.append(5)
        completed = true
    }

    @Action mutating func bothTargets() throws {
        try #when(!completed && !head.pending.isEmpty)
        try #when(shared.hasRoom(for: Self._swiftTLAWrites(.bothTargets, to: \Self.shared.pending)))
        try #when(other.hasRoom(for: Self._swiftTLAWrites(.bothTargets, to: \Self.other.pending)))
        try #when(publications.hasRoom(for: Self._swiftTLAWrites(.bothTargets, to: \Self.publications.pending)))
        head.removeFirst()
        shared.append(1)
        other.append(4)
        publications.append(5)
        completed = true
    }

    @Action mutating func oneTarget() throws {
        try #when(!completed && !head.pending.isEmpty)
        try #when(shared.hasRoom(for: Self._swiftTLAWrites(.oneTarget, to: \Self.shared.pending)))
        try #when(other.hasRoom(for: Self._swiftTLAWrites(.oneTarget, to: \Self.other.pending)))
        try #when(publications.hasRoom(for: Self._swiftTLAWrites(.oneTarget, to: \Self.publications.pending)))
        head.removeFirst()
        if try #oneOf([true, false]) {
            shared.append(1)
        } else {
            other.append(4)
        }
        publications.append(5)
        completed = true
    }

    @Invariant var oneCommit: Bool { !completed || head.pending.isEmpty }
}
