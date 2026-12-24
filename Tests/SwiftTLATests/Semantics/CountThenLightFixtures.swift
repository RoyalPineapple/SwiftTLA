import SwiftTLA
import SwiftTLAMacros

// A step that checks after it writes: the lamp's check reads the count the call before it changed. The step runs as
// written. Each count is worked out by hand.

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

/// A press counts and then lights the lamp with the new count. The first press lights it with 1; at count 2 the
/// counter says no and nothing changes. States: (0, dark), (1, lit), (2, lit).
@TLAModel
struct CountThenLight {
    @Owned private(set) var counter = GatedCounter()
    @Owned private(set) var lamp = ThresholdLamp()

    @Action mutating func press() throws {
        try counter.add()
        try lamp.light(seen: counter.count)
    }
}
