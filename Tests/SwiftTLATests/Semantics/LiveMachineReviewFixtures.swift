import SwiftTLA
import SwiftTLAMacros

// Models from soundness reviews of the app's entry points. Each runs through `Machine.send` and must end in a state the
// check (and TLC) reaches.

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

/// A seeded generator, so each run picks differently but reproducibly.
struct ReviewSeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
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

/// The check never lets `press` run, because the member is never idle.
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
