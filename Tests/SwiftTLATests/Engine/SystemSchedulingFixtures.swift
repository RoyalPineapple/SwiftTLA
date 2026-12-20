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
        try #when(sent < 2)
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

@Effects enum SplitAndEchoOut: Hashable, Sendable { case bothBack }

/// The splitter is owned: its outputs are taken in the step that makes them, and sent through the doors of the two
/// linked echoes. Each echo's answer is in flight and comes back later, so every message is a delivery of its own.
@TLAModel(effects: SplitAndEchoOut.self)
struct SplitAndEcho {
    @Owned private(set) var splitter = Splitter()
    @Linked var left = Echo()
    @Linked var right = Echo()

    @Action mutating func split() throws {
        try splitter.split()
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: SplitterOut) throws {
        switch output {
        case .left: try $left.send(.hear)
        case .right: try $right.send(.hear)
        case .bothBack: effects.bothBack()
        }
    }

    @Outputs(of: \Self.$left)
    private mutating func leftSaid(_ output: EchoOut) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }

    @Outputs(of: \Self.$right)
    private mutating func rightSaid(_ output: EchoOut) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }
}

// An inside step that sends on an outer queue: a tap reaches the linked `ButtonEcho` through its door; that delivery
// presses the button, the echo answers inside the step, and the answer leaves `ButtonEcho` as its own output, onto the
// queue of `EchoLamp`'s method for its linked member.

@Effects enum ButtonEchoOut: Hashable, Sendable { case back }

/// A button whose press reaches an echo, in the same step; the echo's answer leaves the model.
@TLAModel(effects: ButtonEchoOut.self)
struct ButtonEcho {
    @Owned private(set) var button = Button()
    @Owned private(set) var echo = Echo()

    @Action mutating func tap() throws {
        try button.tap()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: ButtonOut) {
        switch output {
        case .pressed: echo.hear()
        }
    }

    @Outputs(of: \Self.echo)
    private mutating func echoSaid(_ output: EchoOut) {
        switch output {
        case .back: effects.back()
        }
    }
}

/// The echo's answer, two walls in, lights the bulb.
@TLAModel
struct EchoLamp {
    @Linked var pair = ButtonEcho()
    @Owned private(set) var bulb = Bulb()

    @Action mutating func tap() throws {
        try $pair.send(.tap)
    }

    @Outputs(of: \Self.$pair)
    private mutating func pairSaid(_ output: ButtonEchoOut) {
        switch output {
        case .back: bulb.switchOn()
        }
    }
}
