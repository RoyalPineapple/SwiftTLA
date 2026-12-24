import SwiftTLA
import SwiftTLAMacros

// Attack on a claim of the holder that reads the member's insides: `pendingDeliveries`. (`isIdle`, the other such
// name, is refused by the SwiftTLAGate build plugin.) The relay forwards to its own linked sink, which has no
// outputs, so the stand-in drops the sink and the send. If `pendingDeliveries` lists the sink's door too, the real
// system has two messages in flight where the stand-in can only have one.

@TLAModel
struct Sink {
    @Action mutating func take() {
    }
}

@TLAModel
struct Relay {
    @Linked(capacity: 2) var sink = Sink()

    @Action mutating func forward() throws {
        try $sink.send(.take)
    }
}

@TLAModel
struct Source {
    @Linked var relay = Relay()
    private(set) var sent = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $relay.send(.forward)
    }

    @Invariant var atMostOneInFlight: Bool { pendingDeliveries.count <= 1 }
}
