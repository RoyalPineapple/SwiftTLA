import SwiftTLA
import SwiftTLAMacros

// attack630 A5 (tla/RoomCopy.tla): nothing checked that the holder's piece `SenderWithEcho2StandIn` is the sender with
// the echo replaced and nothing else. Planted (a generator bug): the copy's wall holds 1 message each way, the real
// sender's 2. The stand-in is correct (split-gen's). Fewer messages fit, so the copy holds the sender's claim, which
// the real system breaks (2 pings waiting, 2 answers waiting: 4 unanswered).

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
