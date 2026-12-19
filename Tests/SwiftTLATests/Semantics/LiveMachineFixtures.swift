import SwiftTLA
import SwiftTLAMacros

// Models an application runs with `send` and `connect`: one with members and a wire, and one without members whose
// process changes its state after an output.

@Effects enum DoorButtonOut: Hashable, Sendable {
    case clicked
    case pressed
}

/// Clicks, then asks the chime to ring.
@TLAModel(effects: DoorButtonOut.self)
struct DoorButton {
    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < 3)
        presses += 1
        effects.clicked()
        effects.pressed()
    }
}

@Effects enum ChimeOut: Hashable, Sendable { case rang(count: Int) }

/// Rings and says how often it has rung. A muted chime refuses to ring.
@TLAModel(effects: ChimeOut.self)
struct Chime {
    fileprivate(set) var rings = 0
    fileprivate(set) var muted = false

    @Action mutating func ring() throws {
        try #when(!muted)
        rings += 1
        effects.rang(count: rings)
    }

    @Action mutating func mute() {
        muted = true
    }
}

/// A button wired to a chime on a wire that holds one message. Both the click and the ring leave the model.
@TLAModel
struct Doorbell {
    @Child private(set) var button = DoorButton()
    @Child private(set) var chime = Chime()

    @Wiring var wires: Wires<Self> {
        Wire(\.button, .pressed, to: \.chime, .ring)
        Passthrough(\.button, .press)
        Passthrough(\.button, .clicked)
        Passthrough(\.chime, .mute)
        Passthrough(\.chime, .rang)
    }
}

@Effects enum KettleOut: Hashable, Sendable {
    case started
    case boiled
}

/// Says it started as soon as it is switched on; its process boils the water in a later turn.
@TLAModel(effects: KettleOut.self)
struct Kettle {
    fileprivate(set) var on = false
    fileprivate(set) var boiling = false

    @Action mutating func switchOn() throws {
        try #when(!on)
        on = true
        effects.started()
    }

    @Process private static func run() async throws {
        try await boil()
    }

    @Step private mutating func boil() throws {
        try #when(on)
        boiling = true
        effects.boiled()
    }
}

/// A process that never stops: it is never idle.
@TLAModel
struct Spinner {
    fileprivate(set) var turn = 0

    @Process private static func run() async throws {
        while true { try await spin() }
    }

    @Step private mutating func spin() {
        turn = turn == 2 ? 0 : turn + 1
    }
}
