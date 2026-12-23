import SwiftTLA
import SwiftTLAMacros

// A system in which two deliveries are enabled at once, so the order a running system picks is visible: the splitter
// sends to two echoes in one step, and each echo answers it.

@TLAModel
struct Splitter {
    @Outputs enum Output: Hashable, Sendable { case left, right, bothBack }

    fileprivate(set) var sent = 0
    fileprivate(set) var acknowledged = 0

    @Action mutating func split() throws {
        try #when(sent < 2)
        sent += 1
        outputs.left()
        outputs.right()
    }

    /// The second acknowledgement sends `bothBack`, which the system passes through: an output of the system.
    @Action mutating func acknowledge() {
        acknowledged += 1
        if acknowledged == 2 {
            outputs.bothBack()
        }
    }
}

@TLAModel
struct Echo {
    @Outputs enum Output: Hashable, Sendable { case back }

    fileprivate(set) var heard = 0

    @Action mutating func hear() {
        heard += 1
        outputs.back()
    }
}

/// The splitter is owned: its outputs are taken in the step that makes them, and sent through the doors of the two
/// linked echoes. Each echo's answer is in flight and comes back later, so every message is a delivery of its own.
@TLAModel
struct SplitAndEcho {
    @Outputs enum Output: Hashable, Sendable { case bothBack }

    @Owned private(set) var splitter = Splitter()
    @Linked var left = Echo()
    @Linked var right = Echo()

    @Action mutating func split() throws {
        try splitter.split()
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: Splitter.Output) throws {
        switch output {
        case .left: try $left.send(.hear)
        case .right: try $right.send(.hear)
        case .bothBack: outputs.bothBack()
        }
    }

    @Outputs(of: \Self.$left)
    private mutating func leftSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }

    @Outputs(of: \Self.$right)
    private mutating func rightSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }
}

// An inside step that sends on an outer queue: a tap reaches the linked `ButtonEcho` through its door; that delivery
// presses the button, the echo answers inside the step, and the answer leaves `ButtonEcho` as its own output, onto the
// queue of `EchoLamp`'s method for its linked member.

/// A button whose press reaches an echo, in the same step; the echo's answer leaves the model.
@TLAModel
struct ButtonEcho {
    @Outputs enum Output: Hashable, Sendable { case back }

    @Owned private(set) var button = Button()
    @Owned private(set) var echo = Echo()

    @Action mutating func tap() throws {
        try button.tap()
    }

    @Outputs(of: \Self.button)
    private mutating func buttonSaid(_ output: Button.Output) {
        switch output {
        case .pressed: echo.hear()
        }
    }

    @Outputs(of: \Self.echo)
    private mutating func echoSaid(_ output: Echo.Output) {
        switch output {
        case .back: outputs.back()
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
    private mutating func pairSaid(_ output: ButtonEcho.Output) {
        switch output {
        case .back: bulb.switchOn()
        }
    }
}
