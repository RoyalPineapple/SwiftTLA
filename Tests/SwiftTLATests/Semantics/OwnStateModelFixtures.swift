import SwiftTLA
import SwiftTLAMacros

// A model with state and actions of its own next to its members. `AlarmHome` counts its own warnings, is told of a low
// battery by its sensor through a wire to its own action, and rings its siren through a wire from its own effect.
// `FlatAlarmHome` writes the same own part as a third member, `AlarmPanel`, wired the same way: the two reach the
// same states by the same steps.

@Effects enum HomeSensorOut: Hashable, Sendable { case lowBattery }
@Effects enum HomeSirenOut: Hashable, Sendable { case rang }
@Effects enum AlarmOut: Hashable, Sendable { case alarm }

/// Drains once and says so.
@TLAModel(effects: HomeSensorOut.self)
struct HomeSensor {
    fileprivate(set) var drained = false

    @Action mutating func drain() throws {
        try require(!drained)
        drained = true
        effects.lowBattery()
    }
}

/// Rings when told, and says that it rang.
@TLAModel(effects: HomeSirenOut.self)
struct HomeSiren {
    fileprivate(set) var ringing = false

    @Action mutating func ring() {
        ringing = true
        effects.rang()
    }
}

/// The own part of `AlarmHome`, as a model of its own: one warning raises the alarm, one reset ends the watch.
@TLAModel(effects: AlarmOut.self)
struct AlarmPanel {
    fileprivate(set) var level = 0

    @Action mutating func batteryWarning() throws {
        try require(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try require(level == 1)
        level = 2
    }
}

/// Own state, own actions and an own effect next to two members.
@TLAModel(effects: AlarmOut.self)
struct AlarmHome {
    private(set) var level = 0
    private(set) var sensor = HomeSensor()
    private(set) var siren = HomeSiren()

    @Action mutating func batteryWarning() throws {
        try require(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try require(level == 1)
        level = 2
    }

    /// Reads the own state and a member's.
    @Invariant var ringsOnlyAfterWarning: Bool { !siren.ringing || level >= 1 }
    @Invariant var neverReset: Bool { level < 2 }
    @Reachable var quietAgain: Bool { level == 2 && siren.ringing }

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: .batteryWarning)
        Wire(.alarm, to: \.siren, .ring)
        Passthrough(\.sensor, .drain)
        Ignored(\.siren, .rang)
    }
}

/// `AlarmHome` with its own part written as the member `panel`.
@TLAModel
struct FlatAlarmHome {
    private(set) var panel = AlarmPanel()
    private(set) var sensor = HomeSensor()
    private(set) var siren = HomeSiren()

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: \.panel, .batteryWarning)
        Wire(\.panel, .alarm, to: \.siren, .ring)
        Passthrough(\.panel, .batteryWarning)
        Passthrough(\.panel, .reset)
        Passthrough(\.sensor, .drain)
        Ignored(\.siren, .rang)
    }
}

/// A model with an own effect that no wire of its own carries: `alarm` leaves it, under its own name.
@TLAModel(effects: AlarmOut.self)
struct AlarmKeeper {
    private(set) var level = 0
    private(set) var sensor = HomeSensor()

    @Action mutating func batteryWarning() throws {
        try require(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try require(level == 1)
        level = 2
    }

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: .batteryWarning)
        Passthrough(\.sensor, .drain)
    }
}

/// Holds `AlarmKeeper`: wires its own effect and passes its own action through. Its `batteryWarning` is not passed
/// through, so it is no input here.
@TLAModel
struct AlarmEstate {
    private(set) var keeper = AlarmKeeper()
    private(set) var siren = HomeSiren()

    @Wiring var wires: Wires<Self> {
        Wire(\.keeper, .alarm, to: \.siren, .ring)
        Passthrough(\.keeper, .reset)
        Passthrough(\.keeper, .drain)
        Ignored(\.siren, .rang)
    }
}

/// `AlarmEstate` with every model one wall in.
@TLAModel
struct FlatAlarmEstate {
    private(set) var panel = AlarmPanel()
    private(set) var sensor = HomeSensor()
    private(set) var siren = HomeSiren()

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: \.panel, .batteryWarning)
        Wire(\.panel, .alarm, to: \.siren, .ring)
        Passthrough(\.panel, .reset)
        Passthrough(\.sensor, .drain)
        Ignored(\.siren, .rang)
    }
}
