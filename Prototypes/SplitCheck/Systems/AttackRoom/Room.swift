import SwiftTLA
import SwiftTLAMacros

// attack630 A2: P1 compares the stand-in ALONE (no outbox, no room rule) with the member; the holder side runs the
// stand-in linked, where room-first applies. A stand-in step that may send more than the member's step needs more
// room, so it is blocked where the member is not. P1 cannot see it.
// Planted stand-in: ping may answer hi twice (a generator bug). Wall capacity 2 (inbox and outbox).
// Claim of the sender: at most 3 calls are unanswered. Real: 4 (2 answers waiting in the outbox, 2 pings in the inbox).

@TLAModel
struct Echo2 {
    @Outputs
    enum Output: Hashable, Sendable {
        case hi
    }

    @Action mutating func ping() {
        outputs.hi()
    }
}

@TLAModel
struct Sender {
    @Linked(capacity: 2) var echo = Echo2()
    private(set) var sent = 0
    private(set) var heard = 0

    @Action mutating func call() throws {
        try #when(sent < 4)
        sent += 1
        try $echo.send(.ping)
    }

    @Outputs(of: \Self.$echo)
    private mutating func echoSaid(_ output: Echo2.Output) {
        switch output {
        case .hi: heard += 1
        }
    }

    @Invariant var atMostThreeUnanswered: Bool { sent - heard <= 3 }
}
