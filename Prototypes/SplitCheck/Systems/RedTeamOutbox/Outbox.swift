import SwiftTLA
import SwiftTLAMacros

// Attack on soundness step 3: the harness holds the bell `@Owned`, so its `deliver` is an input of the harness and
// waits until the bell's process cannot run, and the bell's outputs leave in the same step, so its outbox is never
// full. In the real system the linked bell takes a message between two process steps, and here its announce step
// also waits for room while `rang` sits in the outbox (capacity 1): the bell takes the second press before it
// announces. In the harness the announce step always runs before the next delivery.

@TLAModel
struct Bell {
    @Outputs
    enum Output: Hashable, Sendable {
        case rang
        case ready
    }

    private(set) var presses = 0
    private(set) var announced = false

    @Action mutating func press() throws {
        try #when(presses < 2)
        if presses == 0 {
            outputs.rang()
        }
        presses += 1
    }

    @Process private static func run() async throws {
        try await announce()
    }

    @Step private mutating func announce() throws {
        try #when(presses >= 1 && !announced)
        announced = true
        outputs.ready()
    }

    /// Holds in the harness; violated in full.
    @Invariant var announcedBeforeSecondPress: Bool { presses < 2 || announced }
}

@TLAModel
struct Ringer {
    @Linked var bell = Bell()
    private(set) var pressed = 0
    private(set) var heard = 0

    @Action mutating func press() throws {
        try #when(pressed < 2)
        pressed += 1
        try $bell.send(.press)
    }

    @Outputs(of: \Self.$bell)
    private mutating func bellSaid(_ output: Bell.Output) {
        switch output {
        case .rang: heard += 1
        case .ready: heard += 1
        }
    }
}
