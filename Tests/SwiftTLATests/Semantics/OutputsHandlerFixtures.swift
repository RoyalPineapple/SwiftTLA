import SwiftTLA
import SwiftTLAMacros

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
