import SwiftTLA
import SwiftTLAMacros

// Two refusable member calls in one action, checked here and read by the gate for the TLA+ export
// (Tests/GateTests/IndependentMemberCheckTests.swift reads this file). Each count is worked out by hand.

/// A lamp that can be flipped three times.
@TLAModel
struct CheckedLamp {
    private(set) var flips = 0

    @Action mutating func flip() throws {
        try #when(flips < 3)
        flips += 1
    }
}

/// A counter that counts to two.
@TLAModel
struct CheckedCounter {
    private(set) var count = 0

    @Action mutating func add() throws {
        try #when(count < 2)
        count += 1
    }
}

/// A press flips the lamp and counts, or does neither. It asks the counter first: the counter's own check runs after
/// the lamp has flipped, and a refusal there would leave the flip done. States: flips = count = 0, 1, 2. Three.
@TLAModel
struct LampAndCounter {
    @Owned private(set) var lamp = CheckedLamp()
    @Owned private(set) var counter = CheckedCounter()

    @Action mutating func press() throws {
        try #when(counter.count < 2)
        try lamp.flip()
        try counter.add()
    }

    @Invariant var flippedEveryCount: Bool { lamp.flips == counter.count }
}

/// A press counts itself, then calls the counter. It tests the counter's condition first, because the counter's check
/// runs after the press's own count. States: presses = count = 0, 1, 2. Three.
@TLAModel
struct CountedPress {
    @Owned private(set) var counter = CheckedCounter()
    private(set) var presses = 0

    @Action mutating func press() throws {
        try #when(counter.count < 2)
        presses += 1
        try counter.add()
    }

    @Invariant var everyPressCounted: Bool { presses == counter.count }
}
