import SwiftTLA
import SwiftTLAMacros

/// A forwarding action and an own output give the model public names of its own: `start` and `done`.
@TLAModel
struct RenamedSplit {
    @Outputs enum Output: Hashable, Sendable { case done }

    @Owned private(set) var splitter = Splitter()
    @Owned private(set) var left = Echo()
    @Owned private(set) var right = Echo()

    @Action mutating func start() throws {
        try splitter.split()
    }

    @Outputs(of: \Self.splitter)
    private mutating func splitterSaid(_ output: Splitter.Output) {
        switch output {
        case .left: left.hear()
        case .right: right.hear()
        case .bothBack: outputs.done()
        }
    }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: Echo.Output) {
        switch output {
        case .back: splitter.acknowledge()
        }
    }
}
