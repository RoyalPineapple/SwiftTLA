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
        try #when(!drained)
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
        try #when(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try #when(level == 1)
        level = 2
    }
}

/// Own state, own actions and an own effect next to two members.
@TLAModel(effects: AlarmOut.self)
struct AlarmHome {
    private(set) var level = 0
    @Child private(set) var sensor = HomeSensor()
    @Child private(set) var siren = HomeSiren()

    @Action mutating func batteryWarning() throws {
        try #when(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try #when(level == 1)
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
    @Child private(set) var panel = AlarmPanel()
    @Child private(set) var sensor = HomeSensor()
    @Child private(set) var siren = HomeSiren()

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
    @Child private(set) var sensor = HomeSensor()

    @Action mutating func batteryWarning() throws {
        try #when(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try #when(level == 1)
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
    @Child private(set) var keeper = AlarmKeeper()
    @Child private(set) var siren = HomeSiren()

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
    @Child private(set) var panel = AlarmPanel()
    @Child private(set) var sensor = HomeSensor()
    @Child private(set) var siren = HomeSiren()

    @Wiring var wires: Wires<Self> {
        Wire(\.sensor, .lowBattery, to: \.panel, .batteryWarning)
        Wire(\.panel, .alarm, to: \.siren, .ring)
        Passthrough(\.panel, .reset)
        Passthrough(\.sensor, .drain)
        Ignored(\.siren, .rang)
    }
}

// Own actions that read and call members. `Stereo` mutes its right speaker and turns its knob from its own actions, and
// reads its left speaker; `FlatStereo` writes the same model by hand as one model. `Porch` beeps a speaker whose beep
// waits on a wire, and mutes it, whose `muted` leaves the porch.

@Effects enum SpeakerOut: Hashable, Sendable { case muted, beeped }

/// Mutes once and says so, turns its knob once to 1 or 2, and beeps whenever it is told.
@TLAModel(effects: SpeakerOut.self)
struct Speaker {
    fileprivate(set) var isMuted = false
    fileprivate(set) var level = 0

    @Action mutating func mute() throws {
        try #when(!isMuted)
        isMuted = true
        effects.muted()
    }

    @Action mutating func turn() throws {
        try #when(level == 0)
        let chosen = try #oneOf(1...2)
        level = chosen
    }

    @Action mutating func beep() {
        effects.beeped()
    }
}

/// Counts the messages it is told.
@TLAModel
struct BeepLog {
    fileprivate(set) var notes = 0

    @Action mutating func note() {
        notes += 1
    }
}

/// Own actions that call a member's action and read a member's state.
@TLAModel
struct Stereo {
    private(set) var quiet = false
    @Child private(set) var left = Speaker()
    @Child private(set) var right = Speaker()

    /// Mutes the right speaker, which refuses when it is muted already. Quiet when the left one was muted first.
    @Action mutating func muteRight() throws {
        try right.mute()
        if leftIsMuted { quiet = true }
    }

    /// Turns the right speaker's knob: its choice is the step's choice.
    @Action mutating func turnRight() throws {
        try right.turn()
    }

    /// A helper that reads a member.
    private var leftIsMuted: Bool { left.isMuted }

    @Invariant var quietOnlyWhenBothMuted: Bool { !quiet || (left.isMuted && right.isMuted) }

    @Wiring var wires: Wires<Self> {
        Passthrough(\.left, .mute)
        Ignored(\.left, .muted, .beeped)
        Ignored(\.right, .muted, .beeped)
    }
}

/// `Stereo` written by hand as one model.
@TLAModel
struct FlatStereo {
    private(set) var quiet = false
    private(set) var leftIsMuted = false
    private(set) var rightIsMuted = false
    private(set) var rightLevel = 0

    @Action mutating func mute() throws {
        try #when(!leftIsMuted)
        leftIsMuted = true
    }

    @Action mutating func muteRight() throws {
        try #when(!rightIsMuted)
        rightIsMuted = true
        if leftIsMuted { quiet = true }
    }

    @Action mutating func turnRight() throws {
        try #when(rightLevel == 0)
        let chosen = try #oneOf(1...2)
        rightLevel = chosen
    }
}

/// Own actions whose member makes a request inside them: a wired one waits, a passed-through one leaves.
@TLAModel
struct Porch {
    private(set) var rings = 0
    @Child private(set) var speaker = Speaker()
    @Child private(set) var log = BeepLog()

    /// Beeps the speaker: its `beeped` waits on the wire to the log.
    @Action mutating func ring() throws {
        try #when(rings < 3)
        rings += 1
        speaker.beep()
    }

    /// Mutes the speaker, which refuses when it is muted already: its `muted` leaves the porch in the same step.
    @Action mutating func hush() throws {
        try speaker.mute()
    }

    @Wiring var wires: Wires<Self> {
        Wire(\.speaker, .beeped, to: \.log, .note)
        Passthrough(\.speaker, .muted)
    }
}
