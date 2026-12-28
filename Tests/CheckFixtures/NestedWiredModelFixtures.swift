import SwiftTLA
import SwiftTLAMacros

// Models with members held by a model with members. A press of the button leaves the remote as the remote's own output,
// reaches the house's `@Outputs` method and crosses the room's wall to the bulb, all inside the step of the tap.
// `FlatHouse` holds the same two leaf models directly: the two must reach the same states by the same steps.

@TLAModel
struct Button {
    @Outputs enum Output: Hashable, Sendable { case pressed }

    fileprivate(set) var presses = 0

    @Action mutating func tap() throws {
        try #when(presses < 2)
        presses += 1
        outputs.pressed()
    }
}

@TLAModel
struct Bulb {
    fileprivate(set) var lit = 0

    @Action mutating func switchOn() {
        lit += 1
    }
}

/// A model with a member and no state of its own: its button's action is its input, its button's output its own.
@TLAModel
struct Remote {
    @Outputs enum Output: Hashable, Sendable { case pressed }

    @Owned private(set) var button = Button()

    @Action mutating func tap() throws {
        try button.tap()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: Button.Output) {
        switch output {
        case .pressed: outputs.pressed()
        }
    }
}

/// A model with a member: its bulb's action is its input.
@TLAModel
struct Room {
    @Owned private(set) var bulb = Bulb()

    @Action mutating func switchOn() {
        bulb.switchOn()
    }

    @Invariant var litAtMostTwice: Bool { bulb.lit <= 2 }
}

/// Two models with members, and the remote's press reaching the room.
@TLAModel
struct House {
    @Owned private(set) var remote = Remote()
    @Owned private(set) var room = Room()

    @Action mutating func tap() throws {
        try remote.tap()
    }

    @Outputs(of: \Self.remote)
    private mutating func remoteSaid(_ output: Remote.Output) {
        switch output {
        case .pressed: room.switchOn()
        }
    }
}

/// The two leaf models of `House`, held directly.
@TLAModel
struct FlatHouse {
    @Owned private(set) var button = Button()
    @Owned private(set) var bulb = Bulb()

    @Action mutating func tap() throws {
        try button.tap()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: Button.Output) {
        switch output {
        case .pressed: bulb.switchOn()
        }
    }
}

/// A model with a linked member of its own, held by another: the delivery at the inner door is an inside step of the
/// outer model, and the counter's claim is checked and reported as `counting.counter.belowTwo`.
@TLAModel
struct TickBox {
    @Owned private(set) var counting = TickCounting()

    @Action mutating func advance() throws {
        try counting.advance()
    }
}

/// A model whose one action takes an argument from a domain of three values.
@TLAModel
struct Recorder {
    fileprivate(set) var last = 0

    @Action mutating func record(@In(0...2) value: Int) {
        last = value
    }
}

/// Forwards the recorder's action with its argument: the box's action is `.record(value:)`.
@TLAModel
struct RecorderBox {
    @Owned private(set) var recorder = Recorder()

    @Action mutating func record(@In(0...2) value: Int) {
        recorder.record(value: value)
    }
}

/// The same, under another name: `.store(value:)`.
@TLAModel
struct RenamedRecorderBox {
    @Owned private(set) var recorder = Recorder()

    @Action mutating func store(@In(0...2) value: Int) {
        recorder.record(value: value)
    }
}

/// The box's action, forwarded once more and renamed: `.keep(value:)`, two walls out.
@TLAModel
struct RecorderShelf {
    @Owned private(set) var box = RecorderBox()

    @Action mutating func keep(@In(0...2) value: Int) {
        box.record(value: value)
    }
}

/// A member's own invariant is checked on every state of the model and reported under the member's role.
/// Its members are declared inside it: a nested model is a member like any other. Each tick waits at the linked
/// counter's door.
@TLAModel
struct TickCounting {
    @TLAModel
    struct Ticker {
        @Outputs enum Output: Hashable, Sendable { case tick }

        fileprivate(set) var ticks = 0

        @Action mutating func advance() throws {
            try #when(ticks < 2)
            ticks += 1
            outputs.tick()
        }
    }

    @TLAModel
    struct Counter {
        fileprivate(set) var count = 0

        @Action mutating func increment() throws {
            try #when(count < 2)
            count += 1
        }

        @Invariant var belowTwo: Bool { count < 2 }
    }

    @Owned private(set) var ticker = Ticker()
    @Linked var counter = Counter()

    @Action mutating func advance() throws {
        try ticker.advance()
    }

    @Outputs(of: \Self.ticker)
    private mutating func tickerSaid(_ output: Ticker.Output) throws {
        switch output {
        case .tick: try $counter.send(.increment)
        }
    }
}
