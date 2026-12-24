import SwiftTLA
import SwiftTLAMacros

// Catalog SS5 (soundness/attack-safety/models/a4/Replay.tla): replay by "same visible run" when the claim reads kept
// state that a free choice changed silently. The shop sends two jobs; the store acks each. The store takes one from
// stock if it has any (`stock`, 1, private: tested only). `taken` is what the claim reads.
// SwiftTLA cannot write the TLA+ claim `aSent = 2 => taken <= 1` on the shop's side: a claim may not read a linked
// member's state. So the store reports `taken` in its ack (which keeps `taken` in the stand-in, as the claim did in
// the TLA+) and the shop's claim reads what it heard: `heardTaken <= 1`.

@TLAModel
struct Store {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack(taken: Int)
    }

    private(set) var stock = 1
    private(set) var taken = 0

    @Action mutating func job() {
        if stock > 0 {
            stock -= 1
            taken += 1
        }
        outputs.ack(taken: taken)
    }
}

@TLAModel
struct Shop {
    @Linked var store = Store()
    private(set) var sent = 0
    private(set) var acks = 0
    private(set) var heardTaken = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $store.send(.job)
    }

    @Outputs(of: \Self.$store)
    private mutating func storeSaid(_ output: Store.Output) {
        switch output {
        case .ack(let taken):
            acks += 1
            heardTaken = taken
        }
    }

    @Invariant var sentTwiceTakenOnce: Bool { heardTaken <= 1 }
}
