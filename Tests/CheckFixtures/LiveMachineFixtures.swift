import SwiftTLA
import SwiftTLAMacros

// Models an application runs with `send` and `connect`: one with a linked member, and one without members whose
// process changes its state after an output.

/// Clicks, then asks the chime to ring.
@TLAModel
struct DoorButton {
    @Outputs enum Output: Hashable, Sendable {
        case clicked
        case pressed
    }

    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < 3)
        presses += 1
        outputs.clicked()
        outputs.pressed()
    }
}

/// Rings and says how often it has rung. A muted chime refuses to ring.
@TLAModel
struct Chime {
    @Outputs enum Output: Hashable, Sendable { case rang(count: Int) }

    fileprivate(set) var rings = 0
    fileprivate(set) var muted = false

    @Action mutating func ring() throws {
        try #when(!muted)
        rings += 1
        outputs.rang(count: rings)
    }

    @Action mutating func mute() {
        muted = true
    }
}

/// A button and a linked chime. A press waits for room for the one ring its `pressed` case sends. Both the click and the ring
/// leave the model.
@TLAModel
struct LiveDoorbell {
    @Outputs enum Output: Hashable, Sendable {
        case clicked
        case rang(count: Int)
    }

    @Owned private(set) var button = DoorButton()
    @Linked(capacity: 2) var chime = Chime()

    @Action mutating func press() throws {
        try button.press()
    }

    @Action mutating func mute() throws {
        try $chime.send(.mute)
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: DoorButton.Output) throws {
        switch output {
        case .clicked: outputs.clicked()
        case .pressed: try $chime.send(.ring)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: Chime.Output) {
        switch output {
        case .rang(let count): outputs.rang(count: count)
        }
    }
}

@TLAModel
struct DoorbellHall {
    @Owned private(set) var bell = LiveDoorbell()
    @Action mutating func mute() throws { try bell.mute() }
    @Action mutating func press() throws { try bell.press() }
    @Outputs(of: \Self.bell) private mutating func receive(_ notice: LiveDoorbell.Output) {
        switch notice {
        case .clicked: break
        case .rang: break
        }
    }
}
