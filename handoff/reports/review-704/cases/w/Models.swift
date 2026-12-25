import SwiftTLA
import SwiftTLAMacros

/// A member whose process takes two silent steps and stops.
@TLAModel
struct Walker {
    private(set) var s = 0
    @Process private static func run() async throws {
        try await a()
        try await b()
    }
    @Step private mutating func a() { s = 1 }
    @Step private mutating func b() { s = 2 }
}

/// Holder whose input refuses (before any write) once the walker is done.
@TLAModel
struct WalkHall {
    @Owned private(set) var w = Walker()
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(w.s == 1)
        n += 1
    }
}

/// Holder of a member that says then walks silently; input refuses.
@TLAModel
struct SayWalk {
    @Outputs enum Output: Hashable, Sendable { case said }
    private(set) var s = 0
    @Process private static func run() async throws {
        try await a()
        try await b()
    }
    @Step private mutating func a() { s = 1; outputs.said() }
    @Step private mutating func b() { s = 2 }
}

@TLAModel
struct SayHall {
    @Owned private(set) var w = SayWalk()
    private(set) var heard = 0
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(w.s == 1)
        n += 1
    }
    @Outputs(of: \Self.w)
    private mutating func wSaid(_ o: SayWalk.Output) {
        switch o { case .said: heard += 1 }
    }
}

/// Member whose process cycles through two states forever, saying nothing.
@TLAModel
struct UpDown {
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

/// Holder: the check never lets `press` run (the member is never idle).
@TLAModel
struct Panel2 {
    @Owned private(set) var u = UpDown()
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(n < 1)
        n += 1
    }
    @Invariant var neverPressed: Bool { n == 0 }
}

/// Single model with the same silent cycle and an input.
@TLAModel
struct SoloCycle {
    private(set) var x = 0
    private(set) var n = 0
    @Process private static func run() async throws {
        while true {
            try await up()
            try await down()
        }
    }
    @Step private mutating func up() { x = 1 }
    @Step private mutating func down() { x = 0 }
    @Action mutating func press() throws {
        try #when(n < 1)
        n += 1
    }
}

@TLAModel
struct Busy {
    @Outputs enum Output: Hashable, Sendable { case moved(x: Int) }
    private(set) var x = 0
    private(set) var y = 0
    private(set) var budget = 0
    @Process private static func run() async throws { while true { try await drift() } }
    @Step private mutating func drift() throws {
        try #when(budget > 0)
        budget -= 1
        x = (x + 1) % 4
        outputs.moved(x: x)
    }
    @Action mutating func fuel() throws {
        try #when(budget < 2)
        budget += 1
    }
    @Action mutating func flip() throws {
        try #when(y < 3)
        y += 1
    }
}

/// Single model: process step + input. Sending the step as an input must be refused, unchanged.
@TLAModel
struct SoloCounter {
    private(set) var value = 0
    private(set) var pokes = 0
    @Process private static func count() async throws { while try await advance() {} }
    @Step private mutating func advance() -> Bool {
        if value == 3 { return false }
        value += 1
        return true
    }
    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
    }
}
