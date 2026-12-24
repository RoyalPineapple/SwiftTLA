import SwiftTLA
import SwiftTLAMacros

// Catalog SL2 (soundness/attack-liveness/specs/Chain.tla): backpressure along a chain A -> B -> C. C takes a message
// only when its private `open` holds, which never happens. A sends two messages; its claim: both leave its outbox.
// In the TLA+ C's door waits on its guard; in SwiftTLA a `#when` in the receiving action is a refusal
// (NoUnacceptedMessage). That is DESIGN.md's open assumption A1 (what a door means).

@TLAModel
struct Sink {
    private(set) var open = false
    private(set) var taken = 0

    @Action mutating func take() throws {
        try #when(open)
        taken += 1
    }
}

@TLAModel
struct Middle {
    @Linked var sink = Sink()

    @Action mutating func pass() throws {
        try $sink.send(.take)
    }
}

@TLAModel
struct Source {
    @Linked var middle = Middle()
    private(set) var count = 0

    /// A process step in the TLA+ (SendA, weakly fair); SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func sendOne() throws {
        try #when(count < 2)
        count += 1
        try $middle.send(.pass)
    }

    /// ClaimA: both messages leave the source's outbox.
    @Eventually var bothLeft: Bool { count == 2 && pendingDeliveries.isEmpty }
}
