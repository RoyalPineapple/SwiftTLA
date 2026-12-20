import SwiftTLA
import SwiftTLAMacros

// A linked sender pushes up to three messages to a receiver. The three models differ only in how many of the sender's
// outputs may wait for the model's `@Outputs` method. The claim fails only when three wait before any is taken.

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
    @Linked var sender = CapacitySender()
    @Owned private(set) var receiver = CapacityReceiver()

    @Action mutating func push() throws {
        try $sender.send(.push)
    }

    @Outputs(of: \Self.$sender)
    private mutating func senderSaid(_ output: PushOut) throws {
        switch output {
        case .message: try receiver.receive()
        }
    }

    @Invariant var noThreeWaiting: Bool { look($sender.pushes) < 3 || receiver.deliveries > 0 }
}

@TLAModel
struct WireCapacityTwo {
    @Linked var sender = CapacitySender()
    @Owned private(set) var receiver = CapacityReceiver()

    @Action mutating func push() throws {
        try $sender.send(.push)
    }

    @Outputs(of: \Self.$sender, capacity: 2)
    private mutating func senderSaid(_ output: PushOut) throws {
        switch output {
        case .message: try receiver.receive()
        }
    }

    @Invariant var noThreeWaiting: Bool { look($sender.pushes) < 3 || receiver.deliveries > 0 }
}

@TLAModel
struct WireCapacityThree {
    @Linked var sender = CapacitySender()
    @Owned private(set) var receiver = CapacityReceiver()

    @Action mutating func push() throws {
        try $sender.send(.push)
    }

    @Outputs(of: \Self.$sender, capacity: 3)
    private mutating func senderSaid(_ output: PushOut) throws {
        switch output {
        case .message: try receiver.receive()
        }
    }

    @Invariant var noThreeWaiting: Bool { look($sender.pushes) < 3 || receiver.deliveries > 0 }
}
