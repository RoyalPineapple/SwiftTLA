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
enum LinkedBellOut: Hashable, Sendable {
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
enum LinkedChimeOut: Hashable, Sendable {
    case chimed(count: Int)
}

/// The bell is owned: its ring is taken inside the step of the press. The chime is linked: the ring is sent through its
/// door and waits, the chime hears it later, on its own, and its answer comes back later still.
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

/// The same two members, both owned: the ring is heard inside the step of the press, and the chime's answer leaves
/// the doorbell in that step.
@TLAModel(effects: LinkedChimeOut.self)
struct OwnedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Owned private(set) var chime = LinkedChime()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBellOut) throws {
        switch output {
        case .ring: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: LinkedChimeOut) {
        switch output {
        case .chimed(let count): effects.chimed(count: count)
        }
    }
}

/// A model with a linked member, held as an owned member: its linked member stays in flight in the model holding it.
@TLAModel(effects: LinkedChimeOut.self)
struct LinkedDoorbellHouse {
    @Owned private(set) var door = LinkedDoorbell()

    @Action mutating func press() throws {
        try door.press()
    }

    @Outputs(of: \Self.door)
    private mutating func doorSaid(_ output: LinkedChimeOut) {
        switch output {
        case .chimed(let count): effects.chimed(count: count)
        }
    }
}

/// `LinkedDoorbell` with room for two messages in the chime's inbox and two in its outbox.
@TLAModel(effects: LinkedChimeOut.self)
struct RoomyLinkedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Linked(capacity: 2) var chime = LinkedChime()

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
