import SwiftTLA
import SwiftTLAMacros

// A model with state and actions of its own next to its members. `AlarmHome` counts its own warnings, is told of a low
// battery by its sensor in its `@Outputs` method, and rings its siren itself. `FlatAlarmHome` writes the same own part
// as a third member, `AlarmPanel`, whose alarm reaches the siren through one more `@Outputs` method. An owned member's
// output is taken inside the step that makes it, so the two reach the same states by the same steps.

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

/// Own state and own actions next to two members. The warning rings the siren itself; the sensor's low battery reaches
/// the model's `@Outputs` method inside the step that drains the sensor, and warns in the same way.
@TLAModel
struct AlarmHome {
    private(set) var level = 0
    @Owned private(set) var sensor = HomeSensor()
    @Owned private(set) var siren = HomeSiren()

    @Action mutating func drain() throws {
        try sensor.drain()
    }

    @Action mutating func batteryWarning() throws {
        try #when(level == 0)
        level = 1
        siren.ring()
    }

    @Action mutating func reset() throws {
        try #when(level == 1)
        level = 2
    }

    /// A low battery warns as `batteryWarning` does, once: after the warning it changes nothing.
    @Outputs(of: \Self.sensor)
    private mutating func sensorSaid(_ output: HomeSensorOut) {
        switch output {
        case .lowBattery:
            if level == 0 {
                level = 1
                siren.ring()
            }
        }
    }

    @Outputs(of: \Self.siren)
    private mutating func sirenSaid(_ output: HomeSirenOut) {
        switch output {
        case .rang: break
        }
    }

    /// Reads the own state and a member's.
    @Invariant var ringsOnlyAfterWarning: Bool { !siren.ringing || level >= 1 }
    @Invariant var neverReset: Bool { level < 2 }
    @Reachable var quietAgain: Bool { level == 2 && siren.ringing }
}

/// `AlarmHome` with its own part written as the member `panel`, whose alarm rings the siren through the model's
/// `@Outputs` method, inside the same step: the two reach the same states by the same steps.
@TLAModel
struct FlatAlarmHome {
    @Owned private(set) var panel = AlarmPanel()
    @Owned private(set) var sensor = HomeSensor()
    @Owned private(set) var siren = HomeSiren()

    @Action mutating func batteryWarning() throws {
        try panel.batteryWarning()
    }

    @Action mutating func reset() throws {
        try panel.reset()
    }

    @Action mutating func drain() throws {
        try sensor.drain()
    }

    @Outputs(of: \Self.sensor)
    private mutating func sensorSaid(_ output: HomeSensorOut) throws {
        switch output {
        case .lowBattery:
            if panel.level == 0 { try panel.batteryWarning() }
        }
    }

    @Outputs(of: \Self.panel)
    private mutating func panelSaid(_ output: AlarmOut) {
        switch output {
        case .alarm: siren.ring()
        }
    }

    @Outputs(of: \Self.siren)
    private mutating func sirenSaid(_ output: HomeSirenOut) {
        switch output {
        case .rang: break
        }
    }
}

/// A model with an own effect: `alarm` leaves it, under its own name.
@TLAModel(effects: AlarmOut.self)
struct AlarmKeeper {
    private(set) var level = 0
    @Owned private(set) var sensor = HomeSensor()

    @Action mutating func drain() throws {
        try sensor.drain()
    }

    @Action mutating func batteryWarning() throws {
        try #when(level == 0)
        level = 1
        effects.alarm()
    }

    @Action mutating func reset() throws {
        try #when(level == 1)
        level = 2
    }

    @Outputs(of: \Self.sensor)
    private mutating func sensorSaid(_ output: HomeSensorOut) {
        switch output {
        case .lowBattery:
            if level == 0 {
                level = 1
                effects.alarm()
            }
        }
    }
}

/// Holds `AlarmKeeper`: rings the siren on its alarm and forwards two of its actions. Its `batteryWarning` is not
/// forwarded, so it is no input here.
@TLAModel
struct AlarmEstate {
    @Owned private(set) var keeper = AlarmKeeper()
    @Owned private(set) var siren = HomeSiren()

    @Action mutating func reset() throws {
        try keeper.reset()
    }

    @Action mutating func drain() throws {
        try keeper.drain()
    }

    @Outputs(of: \Self.keeper)
    private mutating func keeperSaid(_ output: AlarmOut) {
        switch output {
        case .alarm: siren.ring()
        }
    }

    @Outputs(of: \Self.siren)
    private mutating func sirenSaid(_ output: HomeSirenOut) {
        switch output {
        case .rang: break
        }
    }
}

/// `AlarmEstate` with every model one wall in.
@TLAModel
struct FlatAlarmEstate {
    @Owned private(set) var panel = AlarmPanel()
    @Owned private(set) var sensor = HomeSensor()
    @Owned private(set) var siren = HomeSiren()

    @Action mutating func reset() throws {
        try panel.reset()
    }

    @Action mutating func drain() throws {
        try sensor.drain()
    }

    @Outputs(of: \Self.sensor)
    private mutating func sensorSaid(_ output: HomeSensorOut) throws {
        switch output {
        case .lowBattery:
            if panel.level == 0 { try panel.batteryWarning() }
        }
    }

    @Outputs(of: \Self.panel)
    private mutating func panelSaid(_ output: AlarmOut) {
        switch output {
        case .alarm: siren.ring()
        }
    }

    @Outputs(of: \Self.siren)
    private mutating func sirenSaid(_ output: HomeSirenOut) {
        switch output {
        case .rang: break
        }
    }
}

// Own actions that read and call members. `Stereo` mutes its right speaker and turns its knob from its own actions, and
// reads its left speaker; `FlatStereo` writes the same model by hand as one model. `Porch` beeps a speaker whose beep
// its `@Outputs` method logs, and mutes it, whose `muted` leaves the porch as the porch's own.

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
    @Owned private(set) var left = Speaker()
    @Owned private(set) var right = Speaker()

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

    /// Mutes the left speaker.
    @Action mutating func mute() throws {
        try left.mute()
    }

    @Invariant var quietOnlyWhenBothMuted: Bool { !quiet || (left.isMuted && right.isMuted) }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: SpeakerOut) {
        switch output {
        case .muted, .beeped: break
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: SpeakerOut) {
        switch output {
        case .muted, .beeped: break
        }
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

@Effects enum PorchOut: Hashable, Sendable { case muted }

/// Own actions whose member makes an output inside them: the model's `@Outputs` method takes it in the same step,
/// notes a beep in the log and passes the speaker's `muted` out as the porch's own.
@TLAModel(effects: PorchOut.self)
struct Porch {
    private(set) var rings = 0
    @Owned private(set) var speaker = Speaker()
    @Owned private(set) var log = BeepLog()

    /// Beeps the speaker: the `@Outputs` method notes its `beeped` in the log, in this step.
    @Action mutating func ring() throws {
        try #when(rings < 3)
        rings += 1
        speaker.beep()
    }

    /// Mutes the speaker, which refuses when it is muted already.
    @Action mutating func hush() throws {
        try speaker.mute()
    }

    @Outputs(of: \Self.speaker)
    private mutating func speakerSaid(_ output: SpeakerOut) {
        switch output {
        case .beeped: log.note()
        case .muted: effects.muted()
        }
    }
}
