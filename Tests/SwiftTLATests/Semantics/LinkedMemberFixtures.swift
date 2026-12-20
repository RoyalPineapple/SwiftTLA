import SwiftTLA
import SwiftTLAMacros

/// A bell that rings up to twice.
@TLAModel(effects: LinkedBellOut.self)
struct LinkedBell {
    private(set) var rings = 0

    @Action mutating func press() throws {
        try #when(rings < 2)
        rings += 1
        effects.ring()
    }
}

@Effects
enum LinkedBellOut {
    case ring
}

/// A chime that counts the rings it heard and says so.
@TLAModel(effects: LinkedChimeOut.self)
struct LinkedChime {
    private(set) var heard = 0

    @Action mutating func hear() throws {
        heard += 1
        effects.chimed(count: heard)
    }
}

@Effects
enum LinkedChimeOut {
    case chimed(count: Int)
}

/// The bell is owned: a press is one run. The chime is linked: the ring is sent through its door and waits, the chime
/// hears it after the run of the press, on its own, and its answer comes back later still.
@TLAModel(effects: LinkedChimeOut.self)
struct LinkedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Linked var chime = LinkedChime()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBellOut) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: LinkedChimeOut) {
        switch output {
        case .chimed(let count): effects.chimed(count: count)
        }
    }

    @Invariant var heardNoMoreThanRung: Bool { look($chime.heard) <= bell.rings }
}

/// The same two members as children: the ring is heard inside the run of the press.
@TLAModel
struct OwnedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Owned private(set) var chime = LinkedChime()

    @Wiring var wires: Wires<Self> {
        Wire(\.bell, .ring, to: \.chime, .hear, capacity: 2)
        Passthrough(\.bell, .press)
        Passthrough(\.chime, .chimed)
    }
}

/// A model with a peer, held as a child: its peer stays in flight in the model holding it.
@TLAModel
struct LinkedDoorbellHouse {
    @Owned private(set) var door = LinkedDoorbell()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.door, .press)
        Passthrough(\.door, .chimed)
    }
}
