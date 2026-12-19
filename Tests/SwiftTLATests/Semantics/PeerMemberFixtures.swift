import SwiftTLA
import SwiftTLAMacros

/// A bell that rings up to twice.
@TLAModel(effects: PeerBellOut.self)
struct PeerBell {
    private(set) var rings = 0

    @Action mutating func press() throws {
        try #when(rings < 2)
        rings += 1
        effects.ring()
    }
}

@Effects
enum PeerBellOut {
    case ring
}

/// A chime that counts the rings it heard and says so.
@TLAModel(effects: PeerChimeOut.self)
struct PeerChime {
    private(set) var heard = 0

    @Action mutating func hear() throws {
        heard += 1
        effects.chimed(count: heard)
    }
}

@Effects
enum PeerChimeOut {
    case chimed(count: Int)
}

/// The bell is a child: a press is one run. The chime is a peer: the ring is in flight on its wire, and the chime
/// hears it after the run of the press, on its own.
@TLAModel
struct PeerDoorbell {
    @Child private(set) var bell = PeerBell()
    @Peer private(set) var chime = PeerChime()

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.chime, .hear, capacity: 2)
        Passthrough(\.bell, .press)
        Passthrough(\.chime, .chimed)
    }

    @Invariant var heardNoMoreThanRung: Bool { chime.heard <= bell.rings }
}

/// The same two members as children: the ring is heard inside the run of the press.
@TLAModel
struct ChildDoorbell {
    @Child private(set) var bell = PeerBell()
    @Child private(set) var chime = PeerChime()

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.chime, .hear, capacity: 2)
        Passthrough(\.bell, .press)
        Passthrough(\.chime, .chimed)
    }
}

/// A model with a peer, held as a child: its peer stays in flight in the model holding it.
@TLAModel
struct PeerDoorbellHouse {
    @Child private(set) var door = PeerDoorbell()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.door, .press)
        Passthrough(\.door, .chimed)
    }
}
