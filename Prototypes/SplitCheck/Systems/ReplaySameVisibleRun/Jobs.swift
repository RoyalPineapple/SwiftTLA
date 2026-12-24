import SwiftTLA
import SwiftTLAMacros

// Catalog SS5 (soundness/attack-safety/models/a4/Replay.tla): a visible run that the full system reproduces while
// the claim holds. The sender sends two jobs; the taker acks each, and takes one from its stock while it has any.
// `stock` never leaves the taker, so a piece may make it a free choice; then `taken` can reach 2 on the piece. The
// visible run (the sender's fields and the wall's queues) is the same in the full system, where `taken` stays 1.

@TLAModel
struct Taker {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack
    }

    private(set) var stock = 1
    private(set) var taken = 0
    private(set) var jobs = 0

    @Action mutating func job() {
        jobs += 1
        if stock > 0 {
            stock -= 1
            taken += 1
        }
        outputs.ack()
    }

    /// SentTwiceTakenOnce: holds in full (one in stock).
    @Invariant var sentTwiceTakenOnce: Bool { jobs < 2 || taken <= 1 }
}

@TLAModel
struct Sender {
    @Linked var taker = Taker()
    private(set) var sent = 0
    private(set) var acks = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $taker.send(.job)
    }

    @Outputs(of: \Self.$taker)
    private mutating func takerSaid(_ output: Taker.Output) {
        switch output {
        case .ack: acks += 1
        }
    }
}

/// The piece of a4's side A: the taker with `stock` dropped, so taking is a free choice.
@TLAModel
struct TakerFree {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack
    }

    private(set) var taken = 0
    private(set) var jobs = 0

    @Action mutating func job() throws {
        jobs += 1
        if try #oneOf([true, false]) {
            taken += 1
        }
        outputs.ack()
    }

    @Invariant var sentTwiceTakenOnce: Bool { jobs < 2 || taken <= 1 }
}

@TLAModel
struct SenderWithFreeTaker {
    @Linked var taker = TakerFree()
    private(set) var sent = 0
    private(set) var acks = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $taker.send(.job)
    }

    @Outputs(of: \Self.$taker)
    private mutating func takerSaid(_ output: TakerFree.Output) {
        switch output {
        case .ack: acks += 1
        }
    }
}
