import SwiftTLA
import SwiftTLAMacros

/// Counts to two and starts again: no deadlock, and the invariant holds in all three states.
@TLAModel
struct CyclingCounter {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Action mutating func reset() throws {
        try require(value == 2)
        value = 0
    }

    @Invariant var belowThree: Bool { value < 3 }
}

/// Counts one step too far: the invariant fails at three.
@TLAModel
struct OvershootingCounter {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try require(value < 3)
        value += 1
    }

    @Action mutating func reset() throws {
        try require(value == 3)
        value = 0
    }

    @Invariant var belowThree: Bool { value < 3 }
}

/// The first step adds past `Int.max`, which traps in the author's own `+=`.
@TLAModel
struct OverflowingCounter {
    private(set) var count: Int = Int.max

    @Action mutating func increment() throws {
        count += 1
    }
}

/// Seat 3 is offered but has no entry, so `sold[3]!` traps.
@TLAModel
struct TicketOffice {
    private(set) var sold: [Int: Bool] = [1: false, 2: false]

    @Action mutating func sell(@In(1...3) seat: Int) throws {
        try require(!sold[seat]!)
        sold[seat] = true
    }
}

/// `CyclingCounter` with a fair step, a state constraint and an action constraint. Neither constraint removes a state
/// of the cycle, so the check holds over the same three states.
@TLAModel
struct ConstrainedCyclingCounter {
    private(set) var value = 0

    @Fair @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Action mutating func reset() throws {
        try require(value == 2)
        value = 0
    }

    @Constraint var belowFive: Bool { value < 5 }

    @ActionConstraint(on: \Self.value)
    func changes(_ before: Int, _ after: Int) -> Bool { before != after }

    @Invariant var belowThree: Bool { value < 3 }
}
