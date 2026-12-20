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

/// A press flips the lamp and counts, or does neither. The counter's check reads only the counter, which the
/// lamp's flip does not change, so both checks run before either body. At count 2 the counter says no and the lamp
/// stays as it was. States: flips = count = 0, 1, 2. Three; a step left half done would add flips 3, count 2.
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
