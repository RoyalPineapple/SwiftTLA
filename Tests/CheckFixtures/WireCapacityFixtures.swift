import SwiftTLA
import SwiftTLAMacros

// A linked sender pushes up to three messages to a receiver. The three models differ only in how many of the sender's
// outputs may wait for the model's `@Outputs` method. The claim fails only when three wait before any is taken.

@TLAModel
struct CapacitySender {
    @Outputs enum Output: Hashable, Sendable { case message }

    fileprivate(set) var pushes = 0

    @Action mutating func push() throws {
        try #when(pushes < 3)
        pushes += 1
        outputs.message()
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
    private mutating func senderSaid(_ output: CapacitySender.Output) throws {
        switch output {
        case .message: try receiver.receive()
        }
    }

    @Invariant var noThreeWaiting: Bool { pendingDeliveries.filter { $0 == .senderOutput }.count < 3 || receiver.deliveries > 0 }
}

@TLAModel
struct WireCapacityTwo {
    @Linked(capacity: 2) var sender = CapacitySender()
    @Owned private(set) var receiver = CapacityReceiver()

    @Action mutating func push() throws {
        try $sender.send(.push)
    }

    @Outputs(of: \Self.$sender)
    private mutating func senderSaid(_ output: CapacitySender.Output) throws {
        switch output {
        case .message: try receiver.receive()
        }
    }

    @Invariant var noThreeWaiting: Bool { pendingDeliveries.filter { $0 == .senderOutput }.count < 3 || receiver.deliveries > 0 }
}

@TLAModel
struct WireCapacityThree {
    @Linked(capacity: 3) var sender = CapacitySender()
    @Owned private(set) var receiver = CapacityReceiver()

    @Action mutating func push() throws {
        try $sender.send(.push)
    }

    @Outputs(of: \Self.$sender)
    private mutating func senderSaid(_ output: CapacitySender.Output) throws {
        switch output {
        case .message: try receiver.receive()
        }
    }

    @Invariant var noThreeWaiting: Bool { pendingDeliveries.filter { $0 == .senderOutput }.count < 3 || receiver.deliveries > 0 }
}
