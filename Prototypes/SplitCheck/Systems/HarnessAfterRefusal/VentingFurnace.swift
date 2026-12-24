import SwiftTLA
import SwiftTLAMacros
import SplitShared

// The furnace of ThermostatBugEagerVent, renamed so it can sit beside the correct one.
/// The furnace. Its warm-up and cool-down are private processes; it reports when it reaches the level it was lit for,
/// and when it is cold again.
@TLAModel
struct VentingFurnace {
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

