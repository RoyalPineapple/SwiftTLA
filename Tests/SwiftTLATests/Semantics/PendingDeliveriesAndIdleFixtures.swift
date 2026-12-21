import SwiftTLA
import SwiftTLAMacros

// Models whose claims read what waits on their own wires (`pendingDeliveries`) and whether they are idle (`isIdle`).

@Outputs enum KnobOut: Hashable, Sendable { case turned(level: Int, loud: Bool) }

/// Turns twice, and says each time to which level and whether it is loud now.
@TLAModel(outputs: KnobOut.self)
struct Knob {
    fileprivate(set) var level = 0

    @Action mutating func turn() throws {
        try #when(level < 2)
        level += 1
        if level == 2 {
            outputs.turned(level: level, loud: true)
        } else {
            outputs.turned(level: level, loud: false)
        }
    }
}

/// Shows the level it is told.
@TLAModel
struct Dial {
    fileprivate(set) var shown = 0
    fileprivate(set) var loud = false

    @Action mutating func show(@In(0...2) level: Int, loud isLoud: Bool) {
        shown = level
        loud = isLoud
    }
}

/// Two speakers and a knob, each linked: what the room sends them and what they answer waits on the room's wires. The
/// knob's turns wait for the room's method on a queue that holds two.
@TLAModel
struct QuietRoom {
    @Linked var left = Speaker()
    @Linked var right = Speaker()
    @Linked(capacity: 2) var knob = Knob()
    @Owned private(set) var log = BeepLog()
    @Owned private(set) var dial = Dial()

    @Action mutating func mute() throws {
        try $left.send(.mute)
    }

    @Action mutating func muteRight() throws {
        try $right.send(.mute)
    }

    @Action mutating func turn() throws {
        try $knob.send(.turn)
    }

    @Outputs(of: \Self.$left)
    private mutating func leftSaid(_ output: SpeakerOut) {
        switch output {
        case .muted: log.note()
        case .beeped: break
        }
    }

    @Outputs(of: \Self.$right)
    private mutating func rightSaid(_ output: SpeakerOut) {
        switch output {
        case .muted: log.note()
        case .beeped: break
        }
    }

    @Outputs(of: \Self.$knob)
    private mutating func knobSaid(_ output: KnobOut) {
        switch output {
        case .turned(let level, let loud): dial.show(level: level, loud: loud)
        }
    }

    /// Every wire's messages, wire by wire in the order written, the oldest first on each: the members' outputs, then
    /// what the room sent through the doors.
    @Reachable var everyWireWaits: Bool {
        pendingDeliveries == [.leftOutput, .rightOutput, .knobOutput, .knobOutput]
    }

    /// Fails: four messages can wait at once, one from each speaker and two from the knob.
    @Invariant var neverFourWaiting: Bool { pendingDeliveries.count < 4 }

    /// Every member takes every message the room sends it once, and the room takes every output, so the room is idle
    /// exactly when nothing waits.
    @Invariant var idleExactlyWhenNothingWaits: Bool { isIdle == pendingDeliveries.isEmpty }
}

/// A lamp that is lit refuses a second ring, which waits for ever at its door: the model is quiet, and not idle.
@TLAModel
struct StuckBell {
    @Owned private(set) var bell = Bell()
    @Linked var lamp = Lamp()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: BellOut) throws {
        switch output {
        case .ring: try $lamp.send(.light)
        }
    }

    @Reachable var waitsWhileLit: Bool { bell.presses == 2 && !isIdle && pendingDeliveries == [.sentTo_lamp] }
}
