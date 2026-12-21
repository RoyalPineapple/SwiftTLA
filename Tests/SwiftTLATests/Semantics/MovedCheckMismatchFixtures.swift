import SwiftTLA
import SwiftTLAMacros

// A model the gate refuses, so the gate never reads this file: the lamp's check reads the counter, which the call
// before it changes. A debug build runs the press both ways and names the lamp's call.

/// A counter that counts to two.
@TLAModel
struct GatedCounter {
    private(set) var count = 0

    @Action mutating func add() throws {
        try #when(count < 2)
        count += 1
    }
}

/// A lamp that lights only once something has been seen.
@TLAModel
struct ThresholdLamp {
    private(set) var lit = false

    @Action mutating func light(@In(0...2) seen: Int) throws {
        try #when(seen > 0)
        lit = true
    }
}

/// As written, a press counts and then lights the lamp with the new count, 1. With the lamp's check first, the
/// lamp sees the old count, 0, and the press says no.
@TLAModel
struct CountThenLight {
    @Owned private(set) var counter = GatedCounter()
    @Owned private(set) var lamp = ThresholdLamp()

    @Action mutating func press() throws {
        try counter.add()
        try lamp.light(seen: counter.count)
    }
}
