import SwiftTLA
import SwiftTLAMacros

// Holders of owned members that SwiftTLATests runs (LiveMachineTests, LiveMachineReviewTests, SettleCheckTests):
// a model that holds members needs the whole target's checked operations, so they live in this target.

/// A member that counts past a third of the step guard, then keeps writing the same value back: from there each turn
/// is a stutter, no step, so its runs end.
@TLAModel
struct CappedCounter {
    private(set) var armed = false
    private(set) var count = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while try await counting() {}
    }

    @Step private mutating func counting() throws -> Bool {
        try #when(armed)
        if count < 33_000 {
            count += 1
        } else {
            count = 33_000
        }
        return true
    }
}

/// Its holder arms it: the holder's run takes the member's turns in place and compares the value written.
@TLAModel
struct CappedHost {
    @Owned private(set) var counter = CappedCounter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        try counter.arm()
        pokes = 1
    }
}

/// The same with a collection: keeping its old value would copy it, so its turn runs on a copy that the run compares.
@TLAModel
struct CappedCollector {
    private(set) var armed = false
    private(set) var seen: Set<Int> = []

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        while try await collecting() {}
    }

    @Step private mutating func collecting() throws -> Bool {
        try #when(armed)
        if seen.count < 3 {
            seen.insert(seen.count)
        } else {
            seen.insert(0)
        }
        return true
    }
}

@TLAModel
struct CollectorHost {
    @Owned private(set) var collector = CappedCollector()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes == 0)
        try collector.arm()
        pokes = 1
    }
}

/// A member that counts to 3, then keeps writing 3 back: from there its turn is a stutter, no step, so it keeps its
/// holder from no input.
@TLAModel
struct RepeatCapCounter {
    private(set) var armed = false
    private(set) var count = 0

    @Action mutating func arm() {
        armed = true
    }

    @Process private static func run() async throws {
        while try await counting() {}
    }

    @Step private mutating func counting() throws -> Bool {
        try #when(armed)
        if count < 3 {
            count += 1
        } else {
            count = 3
        }
        return true
    }
}

/// Its holder may be poked again once the member has settled, which breaks `pokedOnce`.
@TLAModel
struct RePokeHost {
    @Owned private(set) var counter = RepeatCapCounter()
    private(set) var pokes = 0

    @Invariant var pokedOnce: Bool { pokes < 2 }

    @Action mutating func poke() throws {
        try #when(pokes < 2)
        counter.arm()
        pokes += 1
    }
}

/// Counts its one cell up to 2, then keeps writing 2 back: a turn that comes back to its own place and writes an array,
/// so it runs in place without comparing, and from 2 on it changes nothing.
@TLAModel
struct ArrayStutter {
    private(set) var cells = [0]

    @Process private static func run() async throws {
        while try await touch() {}
    }

    @Step private mutating func touch() -> Bool {
        if cells[0] < 2 {
            cells[0] += 1
        } else {
            cells[0] = 2
        }
        return true
    }
}

/// Takes two pokes. In the check its member settles at 2, so both are taken.
@TLAModel
struct ArrayStutterHost {
    @Owned private(set) var member = ArrayStutter()
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
    }
}

/// A member whose input picks a face and refuses a two.
@TLAModel
struct ReviewDice {
    private(set) var face = 0
    @Action mutating func roll() throws {
        let f = try #oneOf(1...3)
        try #when(f != 2, "two is blocked")
        face = f
    }
}

/// A holder whose input picks a bet and calls its member's picking input (review-inplace-oneof, case A).
@TLAModel
struct ReviewDiceTable {
    @Owned private(set) var dice = ReviewDice()
    private(set) var bet = 0
    private(set) var rounds = 0
    @Action mutating func play() throws {
        let b = try #oneOf([1, 2])
        try #when(rounds < 2, "two rounds")
        try dice.roll()
        bet = b
        rounds += 1
    }
}

/// A member whose one process turn picks and refuses a two.
@TLAModel
struct ReviewDiceWorker {
    private(set) var rolled = 0
    @Process private static func run() async throws { try await roll() }
    @Step private mutating func roll() throws {
        let next = try #oneOf(1...3)
        try #when(next != 2, "two is refused")
        rolled = next
    }
}

/// A holder whose member's process turn picks (review-inplace-oneof, case B).
@TLAModel
struct ReviewDiceDesk {
    @Owned private(set) var worker = ReviewDiceWorker()
    private(set) var rings = 0
    @Action mutating func ring() throws {
        try #when(rings == 0)
        rings += 1
    }
}

/// A member whose process cycles between two states forever and says nothing.
@TLAModel
struct ReviewUpDown {
    private(set) var x = 0
    @Process private static func run() async throws {
        while true {
            try await up()
            try await down()
        }
    }
    @Step private mutating func up() { x = 1 }
    @Step private mutating func down() { x = 0 }
}

/// Even while the member cycles, accepting press must expose the failed invariant.
@TLAModel
struct ReviewPanel {
    @Owned private(set) var u = ReviewUpDown()
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(n < 1)
        n += 1
    }
    @Invariant var neverPressed: Bool { n == 0 }
}

/// A member whose process takes two silent steps and stops.
@TLAModel
struct ReviewWalker {
    private(set) var s = 0
    @Process private static func run() async throws {
        try await a()
        try await b()
    }
    @Step private mutating func a() { s = 1 }
    @Step private mutating func b() { s = 2 }
}

/// A holder whose input refuses, before any write, once the walker is done.
@TLAModel
struct ReviewWalkHall {
    @Owned private(set) var w = ReviewWalker()
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(w.s == 1)
        n += 1
    }
}
