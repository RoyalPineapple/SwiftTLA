import SwiftTLA
import SwiftTLAMacros

/// A bell that rings up to twice.
@TLAModel
struct LinkedBell {
    @Outputs
    enum Output: Hashable, Sendable {
        case ring
    }

    private(set) var rings = 0

    @Action mutating func press() throws {
        try #when(rings < 2)
        rings += 1
        outputs.ring()
    }
}

/// A chime that counts the rings it heard and says so.
@TLAModel
struct LinkedChime {
    @Outputs
    enum Output: Hashable, Sendable {
        case chimed(count: Int)
    }

    private(set) var heard = 0
    private(set) var accepted = 0

    @Invariant var onePerRequest: Bool { heard == accepted }

    @Action mutating func hear() throws {
        accepted += 1
        heard += 1
        outputs.chimed(count: heard)
    }
}

/// The bell is owned: its ring is taken inside the step of the press. The chime is linked: the ring is sent through its
/// door and waits, the chime hears it later, on its own, and its answer comes back later still.
@TLAModel
struct LinkedDoorbell {
    @Outputs
    enum Output: Hashable, Sendable {
        case chimed(count: Int)
    }

    @Owned private(set) var bell = LinkedBell()
    @Linked var chime = LinkedChime()
    private(set) var confirmed = 0
    private(set) var deliveries = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBell.Output) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: LinkedChime.Output) {
        switch output {
        case .chimed(let count):
            deliveries += 1
            confirmed = count
            outputs.chimed(count: count)
        }
    }

    @Invariant var confirmationsMatch: Bool { confirmed == deliveries && deliveries <= bell.rings }
}

/// The same two members, both owned: the ring is heard inside the step of the press, and the chime's answer leaves
/// the doorbell in that step.
@TLAModel
struct OwnedDoorbell {
    @Outputs
    enum Output: Hashable, Sendable {
        case chimed(count: Int)
    }

    @Owned private(set) var bell = LinkedBell()
    @Owned private(set) var chime = LinkedChime()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBell.Output) throws {
        switch output {
        case .ring: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: LinkedChime.Output) {
        switch output {
        case .chimed(let count): outputs.chimed(count: count)
        }
    }
}

/// A model with a linked member, held as an owned member: its linked member stays in flight in the model holding it.
@TLAModel
struct LinkedDoorbellHouse {
    @Outputs
    enum Output: Hashable, Sendable {
        case chimed(count: Int)
    }

    @Owned private(set) var door = LinkedDoorbell()

    @Action mutating func press() throws {
        try door.press()
    }

    @Outputs(of: \Self.door)
    private mutating func doorSaid(_ output: LinkedDoorbell.Output) {
        switch output {
        case .chimed(let count): outputs.chimed(count: count)
        }
    }
}

/// `LinkedDoorbell` with room for two messages in the chime's inbox and two in its outbox.
@TLAModel
struct RoomyLinkedDoorbell {
    @Outputs
    enum Output: Hashable, Sendable {
        case chimed(count: Int)
    }

    @Owned private(set) var bell = LinkedBell()
    @Linked(capacity: 2) var chime = LinkedChime()
    private(set) var confirmed = 0
    private(set) var deliveries = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBell.Output) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: LinkedChime.Output) {
        switch output {
        case .chimed(let count):
            deliveries += 1
            confirmed = count
            outputs.chimed(count: count)
        }
    }

    @Invariant var confirmationsMatch: Bool { confirmed == deliveries && deliveries <= bell.rings }
}
