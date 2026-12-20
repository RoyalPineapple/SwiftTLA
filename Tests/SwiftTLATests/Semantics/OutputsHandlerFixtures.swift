import SwiftTLA
import SwiftTLAMacros

/// A doorbell that owns its bell and counts the rings it hears in its own `@Outputs` method.
@TLAModel
struct HandledDoorbell {
    @Owned private(set) var bell = LinkedBell()
    private(set) var heard = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBellOut) {
        switch output {
        case .ring: heard += 1
        }
    }

    @Invariant var heardNoMoreThanRung: Bool { heard <= bell.rings }
    @Reachable var heardTwice: Bool { heard == 2 }
}

/// The chime is linked: its output waits in flight, and the doorbell's `@Outputs` method takes it later, as a step of
/// its own.
@TLAModel
struct HandledLinkedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Linked private(set) var chime = LinkedChime()
    private(set) var chimes = 0

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: LinkedChimeOut) {
        switch output {
        case .chimed: chimes += 1
        }
    }

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.chime, .hear, capacity: 2)
        Passthrough(\.bell, .press)
    }

    @Invariant var chimesNoMoreThanHeard: Bool { chimes <= chime.heard }
}
