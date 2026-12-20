import SwiftTLA
import SwiftTLAMacros

// A system in which two deliveries are enabled at once, so the order a running system picks is visible: the splitter
// sends to two echoes in one step, and each echo answers it.

@Effects enum SplitterOut: Hashable, Sendable { case left, right, bothBack }
@Effects enum EchoOut: Hashable, Sendable { case back }

@TLAModel(effects: SplitterOut.self)
struct Splitter {
    fileprivate(set) var sent = 0
    fileprivate(set) var acknowledged = 0

    @Action mutating func split() throws {
        try #when(sent < 2)
        sent += 1
        effects.left()
        effects.right()
    }

    /// The second acknowledgement sends `bothBack`, which the system passes through: an output of the system.
    @Action mutating func acknowledge() {
        acknowledged += 1
        if acknowledged == 2 {
            effects.bothBack()
        }
    }
}

@TLAModel(effects: EchoOut.self)
struct Echo {
    fileprivate(set) var heard = 0

    @Action mutating func hear() {
        heard += 1
        effects.back()
    }
}

@TLAModel
struct SplitAndEcho {
    @Owned private(set) var splitter = Splitter()
    @Owned private(set) var left = Echo()
    @Owned private(set) var right = Echo()

    @Wiring var wires: Wires<Self> {
        Wire(\.splitter, .left, to: \.left, .hear)
        Wire(\.splitter, .right, to: \.right, .hear)
        Wire(\.left, .back, to: \.splitter, .acknowledge, as: "leftBack")
        Wire(\.right, .back, to: \.splitter, .acknowledge, as: "rightBack")
        Passthrough(\.splitter, .split)
        Passthrough(\.splitter, .bothBack)
    }
}

// An inside step that sends on an outer wire: a press waits on the inner wire of `ButtonEcho`; its delivery makes the
// echo answer, and the answer leaves `ButtonEcho` in that step, onto the outer wire of `EchoLamp`.

/// A button wired to an echo; the echo's answer leaves the model.
@TLAModel
struct ButtonEcho {
    @Owned private(set) var button = Button()
    @Owned private(set) var echo = Echo()

    @Wiring var wires: Wires<Self> {
        Wire(\.button, .pressed, to: \.echo, .hear)
        Passthrough(\.button, .tap)
        Passthrough(\.echo, .back)
    }
}

/// The echo's answer, two walls in, lights the bulb: the inner delivery is inside step 2 and sends on wire 1.
@TLAModel
struct EchoLamp {
    @Owned private(set) var pair = ButtonEcho()
    @Owned private(set) var bulb = Bulb()

    @Wiring var wires: Wires<Self> {
        Wire(\.pair, .back, to: \.bulb, .switchOn)
        Passthrough(\.pair, .tap)
    }
}
