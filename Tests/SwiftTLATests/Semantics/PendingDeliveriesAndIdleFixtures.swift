import SwiftTLA
import SwiftTLAMacros

// Models whose claims read what waits on their own wires (`pendingDeliveries`) and whether they are idle (`isIdle`).

@Effects enum KnobOut: Hashable, Sendable { case turned(level: Int, loud: Bool) }

/// Turns twice, and says each time to which level and whether it is loud now.
@TLAModel(effects: KnobOut.self)
struct Knob {
    fileprivate(set) var level = 0

    @Action mutating func turn() throws {
        try #when(level < 2)
        level += 1
        if level == 2 {
            effects.turned(level: level, loud: true)
        } else {
            effects.turned(level: level, loud: false)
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

/// Two speakers whose `muted` effects share a name, so `as:` names the messages of one wire, and a knob whose turns
/// carry two values and wait on a wire that holds two.
@TLAModel
struct QuietRoom {
    @Child private(set) var left = Speaker()
    @Child private(set) var right = Speaker()
    @Child private(set) var log = BeepLog()
    @Child private(set) var knob = Knob()
    @Child private(set) var dial = Dial()

    @Wiring var wires: Wires<Self> {
        Wire(\.left, .muted, to: \.log, .note, as: "leftMuted")
        Wire(\.right, .muted, to: \.log, .note)
        Wire(\.knob, .turned, to: \.dial, Dial.Action.Delivery.show, capacity: 2)
        Passthrough(\.left, .mute)
        Passthrough(\.right, .mute, as: "muteRight")
        Passthrough(\.knob, .turn)
        Ignored(\.left, .beeped)
        Ignored(\.right, .beeped)
    }

    /// Every wire's messages, wire by wire in the order written, the oldest first on each.
    @Reachable var everyWireWaits: Bool {
        pendingDeliveries == [.leftMuted, .muted, .turned((level: 1, loud: false)), .turned((level: 2, loud: true))]
    }

    /// Fails: four messages can wait at once, one on each speaker's wire and two on the knob's.
    @Invariant var neverFourWaiting: Bool { pendingDeliveries.count < 4 }

    /// Every receiver here takes every message, so the room is idle exactly when nothing waits.
    @Invariant var idleExactlyWhenNothingWaits: Bool { isIdle == pendingDeliveries.isEmpty }
}

/// A lamp that is lit refuses a second ring, which waits for ever: the model is quiet, and not idle.
@TLAModel
struct StuckBell {
    @Child private(set) var bell = Bell()
    @Child private(set) var lamp = Lamp()

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.lamp, .light)
        Passthrough(\.bell, .press)
    }

    @Reachable var waitsWhileLit: Bool { lamp.lit && !isIdle && pendingDeliveries == [.ring] }
}
