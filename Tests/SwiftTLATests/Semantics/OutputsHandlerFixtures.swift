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
    private mutating func bellSaid(_ output: LinkedBell.Output) {
        switch output {
        case .ring: heard += 1
        }
    }

    @Invariant var heardNoMoreThanRung: Bool { heard <= bell.rings }
    @Reachable var heardTwice: Bool { heard == 2 }
}

/// A doorbell whose action reads what its `@Outputs` method changed, on the line after the call into its owned bell:
/// the method runs right after the call returns, before the caller's next line.
@TLAModel
struct ReadingDoorbell {
    @Owned private(set) var bell = LinkedBell()
    private(set) var heard = 0
    private(set) var heardWhenPressed = 0

    @Action mutating func press() throws {
        try bell.press()
        heardWhenPressed = heard
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LinkedBell.Output) {
        switch output {
        case .ring: heard += 1
        }
    }

    @Invariant var sawItsOwnRing: Bool { heardWhenPressed == heard }
}

/// The doorbell sends the ring to its linked chime through the door and takes the chime's output later: the sketch's
/// spelling, with no wiring list.
@TLAModel
struct HandledLinkedDoorbell {
    @Owned private(set) var bell = LinkedBell()
    @Linked var chime = LinkedChime()
    private(set) var chimes = 0
    private(set) var confirmed = 0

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
            confirmed = count
            chimes += 1
        }
    }

    @Invariant var eachChimeConfirmed: Bool { chimes == confirmed }
    @Invariant var noExtraChimes: Bool { chimes <= bell.rings }
}

/// A repeater: each time it hears, it says so.
@TLAModel
struct Repeater {
    @Outputs
    enum Output: Hashable, Sendable {
        case said
    }

    private(set) var heard = 0

    @Action mutating func hear() {
        heard = (heard + 1) % 2
        outputs.said()
    }
}

/// Two owned repeaters, each answering the other's output by making it hear again: every step would run forever, so
/// the model is refused before it is checked or run.
@TLAModel
struct EchoingPair {
    @Owned private(set) var left = Repeater()
    @Owned private(set) var right = Repeater()

    @Action mutating func start() {
        left.hear()
    }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: Repeater.Output) {
        switch output {
        case .said: right.hear()
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: Repeater.Output) {
        switch output {
        case .said: relay()
        }
    }

    /// The loop also runs through the model's own methods.
    private mutating func relay() {
        left.hear()
    }
}
