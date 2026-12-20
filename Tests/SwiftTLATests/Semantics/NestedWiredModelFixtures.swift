import SwiftTLA
import SwiftTLAMacros

// Wired models held by a wired model. A press of the button crosses the remote's wall, waits once on the house's one
// wire, then crosses the room's wall to the bulb. `FlatHouse` wires the same two leaf models directly: the two must
// reach the same states by the same steps.

@Effects enum ButtonOut: Hashable, Sendable { case pressed }

@TLAModel(effects: ButtonOut.self)
struct Button {
    fileprivate(set) var presses = 0

    @Action mutating func tap() throws {
        try #when(presses < 2)
        presses += 1
        effects.pressed()
    }
}

@TLAModel
struct Bulb {
    fileprivate(set) var lit = 0

    @Action mutating func switchOn() {
        lit += 1
    }
}

/// A wired model without a wire: its button's action is its input, its button's effect its output.
@TLAModel
struct Remote {
    @Owned private(set) var button = Button()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.button, .tap)
        Passthrough(\.button, .pressed)
    }
}

/// A wired model without a wire: its bulb's action is its input.
@TLAModel
struct Room {
    @Owned private(set) var bulb = Bulb()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.bulb, .switchOn)
    }

    @Invariant var litAtMostTwice: Bool { bulb.lit <= 2 }
}

/// Two wired models and the one wire between them.
@TLAModel
struct House {
    @Owned private(set) var remote = Remote()
    @Owned private(set) var room = Room()

    @Wiring var wires: Wires<Self> {
        Wire(\.remote, .pressed, to: \.room, .switchOn)
        Passthrough(\.remote, .tap)
    }
}

/// The two leaf models of `House`, wired directly.
@TLAModel
struct FlatHouse {
    @Owned private(set) var button = Button()
    @Owned private(set) var bulb = Bulb()

    @Wiring var wires: Wires<Self> {
        Wire(\.button, .pressed, to: \.bulb, .switchOn)
        Passthrough(\.button, .tap)
    }
}

/// A wired model with a wire of its own, held by another: the inner delivery is an inside step of the outer model, and
/// the counter's claim is checked and reported as `counting.counter.belowTwo`.
@TLAModel
struct TickBox {
    @Owned private(set) var counting = TickCounting()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.counting, .advance)
    }
}

/// A model whose one action takes an argument from a domain of three values.
@TLAModel
struct Recorder {
    fileprivate(set) var last = 0

    @Action mutating func record(@In(0...2) value: Int) {
        last = value
    }
}

/// Passes the recorder's action with its argument through: the box's action is `.record(value:)`.
@TLAModel
struct RecorderBox {
    @Owned private(set) var recorder = Recorder()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.recorder, .record)
    }
}

/// The same, under another name: `.store(value:)`.
@TLAModel
struct RenamedRecorderBox {
    @Owned private(set) var recorder = Recorder()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.recorder, .record, as: "store")
    }
}

/// The box's passed-through action, passed through once more and renamed: `.keep(value:)`, two walls out.
@TLAModel
struct RecorderShelf {
    @Owned private(set) var box = RecorderBox()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.box, .record, as: "keep")
    }
}
