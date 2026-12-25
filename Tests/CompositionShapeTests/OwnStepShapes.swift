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

// Holders whose own process turns run beside an input (the soundness review of the second merge, B1): the holder's own
// turns hold no input back, so `press` can come before `tick`, as TLC's graph has it. `#check` must find the same
// graph (OwnStepShapeTests.checkedGraphIsTLCs).

@TLAModel
struct OS_OwnLamp {
    private(set) var on = false
    @Action mutating func toggle() { on = !on }
}

/// A holder with its own one-turn process and a plain owned member. By the ruling, `press` does not wait for `tick`.
@TLAModel
struct OwnTick {
    @Owned private(set) var lamp = OS_OwnLamp()
    private(set) var ticked = false
    private(set) var pressed = false
    @Process private static func run() async throws { try await tick() }
    @Step private mutating func tick() { ticked = true }
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
    }
    @Invariant var pressAfterTick: Bool { !pressed || ticked }
}

/// A member whose process takes two silent steps and stops.
@TLAModel
struct OS_OwnWalker {
    private(set) var s = 0
    @Process private static func run() async throws {
        try await a()
        try await b()
    }
    @Step private mutating func a() { s = 1 }
    @Step private mutating func b() { s = 2 }
}

/// Own process and an owned member with a process: `press` waits for the walker, never for `tick`.
@TLAModel
struct OwnTickW {
    @Owned private(set) var w = OS_OwnWalker()
    private(set) var ticked = false
    private(set) var pressed = false
    @Process private static func run() async throws { try await tick() }
    @Step private mutating func tick() { ticked = true }
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
    }
    @Invariant var pressAfterTick: Bool { !pressed || ticked }
    @Invariant var pressAfterWalk: Bool { !pressed || w.s == 2 }
}

/// Own process that never stops (two silent steps round and round), and a plain owned member.
@TLAModel
struct OwnSpin {
    @Owned private(set) var lamp = OS_OwnLamp()
    private(set) var x = 0
    private(set) var pressed = false
    @Process private static func run() async throws {
        while true {
            try await up()
            try await down()
        }
    }
    @Step private mutating func up() { x = 1 }
    @Step private mutating func down() { x = 0 }
    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
    }
    @Invariant var neverPressed: Bool { !pressed }
}

/// A holder with its own process whose turn says something, and an owned member.
@TLAModel
struct OwnSay {
    @Outputs enum Output: Hashable, Sendable { case ticked }
    @Owned private(set) var lamp = OS_OwnLamp()
    private(set) var n = 0
    private(set) var pressed = 0
    @Process private static func run() async throws { while try await tick() {} }
    @Step private mutating func tick() -> Bool {
        if n == 2 { return false }
        n += 1
        outputs.ticked()
        return true
    }
    @Action mutating func press() throws {
        try #when(pressed < 2)
        pressed += 1
    }
    @Invariant var pressAfterAll: Bool { pressed == 0 || n == 2 }
}
