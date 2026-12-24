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
        on.toggle()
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

/// The second step writes, then calls a member that refuses: the step is not taken, and nothing it wrote stays. Hand
/// count: the first step opens the gate; the second can never run: two states, one step, and the process is stuck.
@Fair @TLAModel
struct OS_Porter {
    @Owned private(set) var gate = OS_Gate()
    private(set) var tries = 0
    @Process private static func run() async throws {
        try await first()
        try await second()
    }
    @Step private mutating func first() throws {
        tries += 1
        try gate.open()
    }
    @Step private mutating func second() throws {
        tries += 1
        try gate.open()
    }
    @Invariant var triedOnce: Bool { tries <= 1 }
}
