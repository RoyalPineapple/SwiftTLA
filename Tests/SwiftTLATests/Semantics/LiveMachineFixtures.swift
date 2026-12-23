import SwiftTLA
import SwiftTLAMacros

// Models an application runs with `send` and `connect`: one with a linked member, and one without members whose
// process changes its state after an output.

@Outputs enum DoorButtonOut: Hashable, Sendable {
    case clicked
    case pressed
}

/// Clicks, then asks the chime to ring.
@TLAModel(outputs: DoorButtonOut.self)
struct DoorButton {
    fileprivate(set) var presses = 0

    @Action mutating func press() throws {
        try #when(presses < 3)
        presses += 1
        outputs.clicked()
        outputs.pressed()
    }
}

@Outputs enum ChimeOut: Hashable, Sendable { case rang(count: Int) }

/// Rings and says how often it has rung. A muted chime refuses to ring.
@TLAModel(outputs: ChimeOut.self)
struct Chime {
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

@Outputs enum DoorbellOut: Hashable, Sendable {
    case clicked
    case rang(count: Int)
}

/// A button and a linked chime, whose door holds one message. Both the click and the ring leave the model.
@TLAModel(outputs: DoorbellOut.self)
struct Doorbell {
    @Owned private(set) var button = DoorButton()
    @Linked var chime = Chime()

    @Action mutating func press() throws {
        try button.press()
    }

    @Action mutating func mute() throws {
        try $chime.send(.mute)
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: DoorButtonOut) throws {
        switch output {
        case .clicked: outputs.clicked()
        case .pressed: try $chime.send(.ring)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: ChimeOut) {
        switch output {
        case .rang(let count): outputs.rang(count: count)
        }
    }
}

@Outputs enum KettleOut: Hashable, Sendable {
    case started
    case boiled
}

/// Says it started as soon as it is switched on; its process boils the water in a later turn.
@TLAModel(outputs: KettleOut.self)
struct Kettle {
    fileprivate(set) var on = false
    fileprivate(set) var boiling = false

    @Action mutating func switchOn() throws {
        try #when(!on)
        on = true
        outputs.started()
    }

    @Process private static func run() async throws {
        try await boil()
    }

    @Step private mutating func boil() throws {
        try #when(on)
        boiling = true
        outputs.boiled()
    }
}

/// A process that never stops: it is never idle.
@TLAModel
struct Spinner {
    fileprivate(set) var turn = 0

    @Process private static func run() async throws {
        while true { try await spin() }
    }

    @Step private mutating func spin() {
        turn = turn == 2 ? 0 : turn + 1
    }
}

/// A deli whose `#when`s say why they refuse: an application sees the reason when a step is refused.
@TLAModel
struct ReasonDeli {
    fileprivate(set) var lastTicket = 0
    fileprivate(set) var made: Set<Int> = []
    fileprivate(set) var collected: Set<Int> = []

    @Action mutating func order() throws {
        try #when(lastTicket < 2)
        lastTicket += 1
    }

    @Action mutating func make(@In(1...2) number: Int) throws {
        try #when(number <= lastTicket, "That ticket has not been bought")
        try #when(!made.contains(number), "Sandwich is already made")
        made.insert(number)
    }

    @Action mutating func collect(@In(1...2) number: Int) throws {
        try #when(made.contains(number) && !collected.contains(number), "Sandwich isn’t ready")
        collected.insert(number)
    }

    @Invariant var collectedWereMade: Bool { collected.isSubset(of: made) }
}
