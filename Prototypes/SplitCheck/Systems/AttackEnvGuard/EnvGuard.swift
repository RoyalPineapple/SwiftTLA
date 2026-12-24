import SwiftTLA
import SwiftTLAMacros

// attack630 A3: P3's cheap form compares the holder's sends with the set of send labels seen ANYWHERE in the harness
// graph. A harness whose send reads its own state (here: send once) passes P3 although it never sends twice.
// The tally's claim: it is added to at most once. The real sender adds twice.

@TLAModel
struct Tally {
    private(set) var received = 0

    @Action mutating func add() {
        received += 1
    }

    @Invariant var atMostOne: Bool { received <= 1 }
}

@TLAModel
struct Adder {
    @Linked var tally = Tally()
    private(set) var count = 0

    @Action mutating func call() throws {
        try #when(count < 2)
        count += 1
        try $tally.send(.add)
    }
}
