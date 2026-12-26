@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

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
