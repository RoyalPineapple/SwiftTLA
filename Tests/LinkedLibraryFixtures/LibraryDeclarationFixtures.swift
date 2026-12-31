import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LibraryCounterModel {
    private(set) var count = 0

    @Action mutating func advance() { count = CounterLibrary.advance(count) }
}

/// The child executes the imported library through a synchronous owned call.
@TLAModel
struct LibraryHoldingModel {
    @Owned private(set) var counter = LibraryCounterModel()

    @Action mutating func advance() { counter.advance() }
}

@TLAModel
struct NestedLibraryModel {
    private(set) var flag = false

    @Action mutating func advance() throws {
        try #when(!flag)
        flag = NestedOuterLibrary.outer(flag)
    }

    @Reachable var canAdvance: Bool { isEnabled(.action(.advance)) }
}

@TLAModel
struct ConfiguredLibraryModel {
    let amount: Int
    private(set) var count = 0

    @Action mutating func advance() { count = CounterLibrary.advance(amount) }
}

@TLAModel
struct LibraryPulse {
    @Outputs enum Output: Hashable, Sendable { case pulse }

    @Process private static func run() async throws {
        try await fire()
    }

    @Step private mutating func fire() {
        outputs.pulse()
    }
}

/// A holder with no inputs or stored fields of its own still needs private handler access.
@TLAModel
struct LibraryPulseCounter {
    @Linked var source = LibraryPulse()
    @Owned private(set) var counter = LibraryCounterModel()

    @Outputs(of: \Self.$source)
    private mutating func received(_ output: LibraryPulse.Output) {
        switch output {
        case .pulse: counter.advance()
        }
    }

    @Invariant var caughtUp: Bool {
        pendingDeliveries.isEmpty && CounterLibrary.advance(counter.count) <= 2
    }
}
