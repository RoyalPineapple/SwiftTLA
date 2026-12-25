import SwiftTLA
import SwiftTLAMacros

// Holders whose own process takes `@Step` turns that call an `@Owned` member. The gate reads this file whole for
// TLC (Tests/GateTests/OwnStepTLCTests.swift), and the one runtime's composer is held to TLC's graphs
// (OwnStepShapeTests.swift), kept in Tests/Fixtures/OwnStepShapes.

@TLAModel
struct OS_Lamp {
    @Outputs enum Output: Hashable, Sendable { case lit }
    private(set) var on = false
    @Action mutating func toggle() {
        on = !on
        if on { outputs.lit() }
    }
}

/// The step toggles the lamp, whose output the desk takes in the same step. Hand count: ticks 0, 1, 2, then finished:
/// four states, three steps.
@Fair @TLAModel
struct OS_Desk {
    @Owned private(set) var lamp = OS_Lamp()
    private(set) var ticks = 0
    private(set) var lit = 0
    @Process private static func run() async throws {
        while try await tick() {}
    }
    @Step private mutating func tick() -> Bool {
        if ticks == 2 { return false }
        ticks += 1
        lamp.toggle()
        return true
    }
    @Outputs(of: \Self.lamp)
    private mutating func lampSaid(_ output: OS_Lamp.Output) {
        switch output {
        case .lit: lit += 1
        }
    }
    @Invariant var inStep: Bool { lamp.on == (ticks % 2 == 1) && lit == (ticks + 1) / 2 }
}

@TLAModel
struct OS_Gate {
    private(set) var opened = false
    @Action mutating func open() throws {
        try #when(!opened)
        opened = true
    }
}

/// Each step calls a member that may refuse, before it writes. Hand count: the first step opens the gate; the second
/// finds it open and is refused, so it can never run: two states, one step, and the process is stuck.
@Fair @TLAModel
struct OS_Porter {
    @Owned private(set) var gate = OS_Gate()
    private(set) var tries = 0
    @Process private static func run() async throws {
        try await first()
        try await second()
    }
    @Step private mutating func first() throws {
        try gate.open()
        tries += 1
    }
    @Step private mutating func second() throws {
        try gate.open()
        tries += 1
    }
    @Invariant var triedOnce: Bool { tries <= 1 }
}

/// A switch that owns a lamp: pressing it twice at most, each press toggling the lamp.
@TLAModel
struct OS_Switch {
    @Outputs enum Output: Hashable, Sendable { case flipped }
    @Owned private(set) var lamp = OS_Lamp()
    private(set) var presses = 0
    @Action mutating func press() throws {
        try #when(presses < 2)
        presses += 1
        lamp.toggle()
    }
    @Outputs(of: \Self.lamp)
    private mutating func lampSaid(_ output: OS_Lamp.Output) {
        switch output {
        case .lit: outputs.flipped()
        }
    }
}

/// The engine's shape (a search driven by its holder's own process): the step reads the owned switch's stored field
/// and calls its action, which calls the switch's own member. Hand count: presses 0, 1, 2, then the step is refused
/// for good: three states, two steps.
@Fair @TLAModel
struct OS_Hall {
    @Owned private(set) var light = OS_Switch()
    private(set) var flips = 0
    @Process private static func run() async throws {
        while true { try await press() }
    }
    @Step private mutating func press() throws {
        try #when(light.presses < 2)
        try light.press()
    }
    @Outputs(of: \Self.light)
    private mutating func lightSaid(_ output: OS_Switch.Output) {
        switch output {
        case .flipped: flips += 1
        }
    }
    @Invariant var flipsFollowLamp: Bool { flips == (light.presses + 1) / 2 }
}

/// A member that counts to two in its own process.
@TLAModel
struct OS_Counter {
    private(set) var count = 0
    @Process private static func run() async throws {
        while try await bump() {}
    }
    @Step private mutating func bump() -> Bool {
        if count == 2 { return false }
        count += 1
        return true
    }
}

/// The holder's own process reads the member twice while the member counts on its own, and an outside input can come
/// at any time, also while the holder's own process can still run: only a member's turn holds outside inputs back,
/// as in TLC's export. TLC: 39 states, 46 steps.
@Fair @TLAModel
struct OS_Reader {
    @Owned private(set) var counter = OS_Counter()
    private(set) var first = -1
    private(set) var second = -1
    private(set) var marked = false
    @Process private static func run() async throws {
        try await lookFirst()
        try await lookSecond()
    }
    @Step private mutating func lookFirst() { first = counter.count }
    @Step private mutating func lookSecond() { second = counter.count }
    @Action mutating func mark() throws {
        try #when(!marked)
        marked = true
    }
    @Invariant var ordered: Bool { second == -1 || second >= first }
}
