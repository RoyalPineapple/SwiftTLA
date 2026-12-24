import SwiftTLA
import SwiftTLAMacros

// Catalog SL7 (soundness/attack-liveness/specs/Starve.tla, Cap=1, Others="real"): two senders into one linked
// receiver. The first sends one request; the second sends, waits for its ack, and sends again, forever. The first's
// claim: it is acked in the end. With weak fairness the second can take the room every time (violated); with strong
// fairness on the senders it cannot (held).
// SwiftTLA's two senders are owned members of the hub bound to its receiver (`\Self.$receiver`).

@TLAModel
struct Receiver {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack(to: Int)
    }

    @Action mutating func request(@In(1...2) from: Int) {
        outputs.ack(to: from)
    }
}

@TLAModel
struct FirstSender {
    @Linked var receiver: Receiver
    private(set) var requested = false
    private(set) var acked = false

    @Action mutating func send() throws {
        try #when(!requested)
        requested = true
        try $receiver.send(.request(from: 1))
    }

    @Action mutating func gotAck() {
        acked = true
    }

    /// Ev1.
    @Eventually var eventuallyAcked: Bool { acked }
}

@TLAModel
struct SecondSender {
    @Linked var receiver: Receiver
    private(set) var requested = false

    @Action mutating func send() throws {
        try #when(!requested)
        requested = true
        try $receiver.send(.request(from: 2))
    }

    @Action mutating func gotAck() {
        requested = false
    }
}

@TLAModel
struct Hub {
    @Linked(capacity: 1) var receiver = Receiver()
    @Owned private(set) var first = FirstSender(receiver: \Self.$receiver)
    @Owned private(set) var second = SecondSender(receiver: \Self.$receiver)

    // The senders' turns: processes in the TLA+; SwiftTLA sends from an action of a model with members, so each is a
    // weakly fair action of the hub.
    @Fair @Action mutating func firstSends() throws {
        try first.send()
    }

    @Fair @Action mutating func secondSends() throws {
        try second.send()
    }

    @Outputs(of: \Self.$receiver)
    private mutating func receiverSaid(_ output: Receiver.Output) {
        switch output {
        case .ack(let to):
            if to == 1 {
                first.gotAck()
            } else {
                second.gotAck()
            }
        }
    }
}

// The same with strong fairness on both senders' turns (Strong=TRUE).

@TLAModel
struct StrongHub {
    @Linked(capacity: 1) var receiver = Receiver()
    @Owned private(set) var first = FirstSender(receiver: \Self.$receiver)
    @Owned private(set) var second = SecondSender(receiver: \Self.$receiver)

    // The senders' turns: processes in the TLA+; SwiftTLA sends from an action of a model with members, so each is a
    // strongly fair action of the hub.
    @Fair(.strong) @Action mutating func firstSends() throws {
        try first.send()
    }

    @Fair(.strong) @Action mutating func secondSends() throws {
        try second.send()
    }

    @Outputs(of: \Self.$receiver)
    private mutating func receiverSaid(_ output: Receiver.Output) {
        switch output {
        case .ack(let to):
            if to == 1 {
                first.gotAck()
            } else {
                second.gotAck()
            }
        }
    }
}
