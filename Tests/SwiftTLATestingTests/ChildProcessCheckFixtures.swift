import SwiftTLA
import SwiftTLAMacros

/// Counts to two and starts again: no deadlock, and the invariant holds in all three states.
@TLAModel
struct CyclingCounter {
    private(set) var value = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Action("reset") mutating func reset() throws {
        try require(value == 2)
        value = 0
    }

    @Invariant("belowThree") var belowThree: Bool { value < 3 }
}

/// Counts one step too far: the invariant fails at three.
@TLAModel
struct OvershootingCounter {
    private(set) var value = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 3)
        value += 1
    }

    @Action("reset") mutating func reset() throws {
        try require(value == 3)
        value = 0
    }

    @Invariant("belowThree") var belowThree: Bool { value < 3 }
}

/// The first step adds past `Int.max`, which traps in the author's own `+=`.
@TLAModel
struct OverflowingCounter {
    private(set) var count: Int = Int.max

    @Action("increment") mutating func increment() throws {
        count += 1
    }
}

/// Seat 3 is offered but has no entry, so `sold[3]!` traps.
@TLAModel
struct TicketOffice {
    private(set) var sold: [Int: Bool] = [1: false, 2: false]

    @Action("sell") mutating func sell(@In(1...3) seat: Int) throws {
        try require(!sold[seat]!)
        sold[seat] = true
    }
}
