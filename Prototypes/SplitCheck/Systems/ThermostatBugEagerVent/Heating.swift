import SwiftTLA
import SwiftTLAMacros
import SplitShared

// A thermostat and the furnace it drives, small enough to check in full: two heat levels, a furnace that warms up
// one step at a time (one step to low, two to high) and cools down the same way, doors that hold one message.
// The thermostat never sees the furnace's flame or its warmth: it only hears `reached` and `cold`. Each heating cycle
// carries a bit that alternates, so a late report from the last cycle is told apart from this one's.

/// The furnace. Its warm-up and cool-down are private processes; it reports when it reaches the level it was lit for,
/// and when it is cold again.
@TLAModel
struct Furnace {
    @Outputs
    enum Report: Hashable, Sendable {
        case reached(level: Level, cycle: Bool)
        case cold(cycle: Bool)
    }

    private(set) var target: Level = .low
    private(set) var cycle = false
    private(set) var burning = false
    private(set) var warmth = 0

    @Action mutating func ignite(level: Level, cycle: Bool) throws {
        try #when(!burning)
        target = level
        self.cycle = cycle
        burning = true
    }

    @Action mutating func shutDown() throws {
        try #when(burning)
        burning = false
        warmth -= 1  // planted bug: vents a step of heat at once, even when there is none
        if warmth <= 0 {
            outputs.cold(cycle: cycle)
        }
    }

    @Process private static func warmUp() async throws {
        while true {
            try await heat()
        }
    }

    @Step private mutating func heat() throws {
        try #when(burning && warmth < threshold(of: target))
        warmth += 1
        if warmth == threshold(of: target) {
            outputs.reached(level: target, cycle: cycle)
        }
    }

    @Process private static func coolOff() async throws {
        while true {
            try await cool()
        }
    }

    @Step private mutating func cool() throws {
        try #when(!burning && warmth > 0)
        warmth -= 1
        if warmth == 0 {
            outputs.cold(cycle: cycle)
        }
    }

    private func threshold(of level: Level) -> Int {
        level == .low ? 1 : 2
    }

    @Invariant var warmthInRange: Bool {
        warmth >= 0 && warmth <= 2
    }
}

@TLAModel
struct Thermostat {
    enum Mode: String, CaseIterable, Hashable, Sendable {
        case off, igniting, running, stopping
    }

    @Linked(capacity: 1) var furnace = Furnace()

    private(set) var mode: Mode = .off
    private(set) var asked: Level = .low
    private(set) var heard: Level = .low
    private(set) var cycle = false
    private(set) var fan = false

    @Action mutating func callForHeat(_ level: Level) throws {
        try #when(mode == .off)
        let next = !cycle
        mode = .igniting
        asked = level
        cycle = next
        try $furnace.send(.ignite(level: level, cycle: next))
    }

    @Fair @Action mutating func satisfied() throws {
        try #when(mode == .running || mode == .igniting)
        mode = .stopping
        fan = false
        try $furnace.send(.shutDown)
    }

    @Outputs(of: \Self.$furnace)
    private mutating func furnaceSaid(_ report: Furnace.Report) {
        switch report {
        case .reached(let level, let reportCycle):
            if mode == .igniting && reportCycle == cycle {
                heard = level
                mode = .running
                fan = true
            }
        case .cold(let reportCycle):
            if mode == .stopping && reportCycle == cycle {
                mode = .off
            }
        }
    }

    @Invariant var fanOnlyWhileRunning: Bool {
        !fan || mode == .running
    }

    @Invariant var runningAtTheAskedLevel: Bool {
        mode != .running || heard == asked
    }

    @AlwaysEventually var backToOff: Bool {
        mode == .off
    }
}
