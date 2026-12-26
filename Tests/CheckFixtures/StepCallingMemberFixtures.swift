import SwiftTLA
import SwiftTLAMacros

/// A lamp the desk owns.
@TLAModel
public struct StepLamp {
    @Outputs public enum Output: Hashable, Sendable { case lit }
    public private(set) var on = false
    public init() {}
    @Action mutating func toggle() {
        on = !on
        if on { outputs.lit() }
    }
}

/// A holder whose own process step calls its owned lamp: the step runs in place on the struct, and `#check` explores it
/// through the composer. Ticks 0, 1, 2, then finished: four states.
@Fair @TLAModel
public struct StepDesk {
    @Owned public private(set) var lamp = StepLamp()
    public private(set) var ticks = 0
    public init() {}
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
    private mutating func lampSaid(_ output: StepLamp.Output) {
        switch output {
        case .lit: break
        }
    }
    @Invariant var lampFollowsTicks: Bool { lamp.on == (ticks % 2 == 1) }
}

/// A desk held by an owner without a process of its own: its step still runs in place, inside the owner's step.
@TLAModel
public struct StepOffice {
    @Owned public private(set) var desk = StepDesk()
    public init() {}
}

/// The desk with a claim that its second tick breaks.
@Fair @TLAModel
public struct StepDeskOverrun {
    @Owned public private(set) var lamp = StepLamp()
    public private(set) var ticks = 0
    public init() {}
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
    private mutating func lampSaid(_ output: StepLamp.Output) {
        switch output {
        case .lit: break
        }
    }
    @Invariant var belowTwo: Bool { ticks < 2 }
}
