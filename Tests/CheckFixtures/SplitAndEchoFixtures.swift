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
    @Linked(capacity: 2) var left = Echo()
    @Linked(capacity: 2) var right = Echo()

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
