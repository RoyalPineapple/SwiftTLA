import SwiftTLA
import SwiftTLAMacros

// A sender pushes up to three messages to a receiver over one wire. The three models differ only in the wire's
// capacity. The claim fails only when three messages wait before any delivery.

@Effects enum PushOut: Hashable, Sendable { case message }

@TLAModel(effects: PushOut.self)
struct CapacitySender {
    fileprivate(set) var pushes = 0

    @Action mutating func push() throws {
        try #when(pushes < 3)
        pushes += 1
        effects.message()
    }
}

@TLAModel
struct CapacityReceiver {
    fileprivate(set) var deliveries = 0

    @Action mutating func receive() throws {
        try #when(deliveries < 3)
        deliveries += 1
    }
}

@TLAModel
struct WireCapacityOne {
    @Child private(set) var sender = CapacitySender()
    @Child private(set) var receiver = CapacityReceiver()

    @Wiring var wires: Wires<Self> {
        Wire(\.sender, .message, to: \.receiver, .receive)
        Passthrough(\.sender, .push)
    }

    @Invariant var noThreeWaiting: Bool { sender.pushes < 3 || receiver.deliveries > 0 }
}

@TLAModel
struct WireCapacityTwo {
    @Child private(set) var sender = CapacitySender()
    @Child private(set) var receiver = CapacityReceiver()

    @Wiring var wires: Wires<Self> {
        Wire(\.sender, .message, to: \.receiver, .receive, capacity: 2)
        Passthrough(\.sender, .push)
    }

    @Invariant var noThreeWaiting: Bool { sender.pushes < 3 || receiver.deliveries > 0 }
}

@TLAModel
struct WireCapacityThree {
    @Child private(set) var sender = CapacitySender()
    @Child private(set) var receiver = CapacityReceiver()

    @Wiring var wires: Wires<Self> {
        Wire(\.sender, .message, to: \.receiver, .receive, capacity: 3)
        Passthrough(\.sender, .push)
    }

    @Invariant var noThreeWaiting: Bool { sender.pushes < 3 || receiver.deliveries > 0 }
}
