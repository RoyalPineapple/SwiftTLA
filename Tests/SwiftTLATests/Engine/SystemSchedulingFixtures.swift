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
        try require(sent < 2)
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
    private(set) var splitter = Splitter()
    private(set) var left = Echo()
    private(set) var right = Echo()

    @Wiring var wires: Wires<Self> {
        Wire(\.splitter, .left, to: \.left, .hear)
        Wire(\.splitter, .right, to: \.right, .hear)
        Wire(\.left, .back, to: \.splitter, .acknowledge)
        Wire(\.right, .back, to: \.splitter, .acknowledge)
        Passthrough(\.splitter, .split)
        Passthrough(\.splitter, .bothBack)
    }
}
