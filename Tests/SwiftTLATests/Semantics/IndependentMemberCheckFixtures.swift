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

/// A press flips the lamp and counts, or does neither. At count 2 the counter says no after the lamp has flipped, and
/// the whole press is undone. States: flips = count = 0, 1, 2. Three; a step left half done would add flips 3, count 2.
@TLAModel
struct LampAndCounter {
    @Owned private(set) var lamp = CheckedLamp()
    @Owned private(set) var counter = CheckedCounter()

    @Action mutating func press() throws {
        try lamp.flip()
        try counter.add()
    }

    @Invariant var flippedEveryCount: Bool { lamp.flips == counter.count }
}

/// A press counts itself, then asks the counter, which may say no. At count 2 the counter says no and the press's
/// own count stays as it was too. States: presses = count = 0, 1, 2. Three.
@TLAModel
struct CountedPress {
    @Owned private(set) var counter = CheckedCounter()
    private(set) var presses = 0

    @Action mutating func press() throws {
        presses += 1
        try counter.add()
    }

    @Invariant var everyPressCounted: Bool { presses == counter.count }
}
