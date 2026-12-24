import SwiftTLA
import SwiftTLAMacros

// attack630 A1: P1 learns which stand-in steps are inputs only from deliveries it has already seen. A stand-in input
// that the harness never delivers counts as an internal step, so it "covers" a real internal step.
// The beeper says hi on its own at start (a process step). The planted stand-in (a generator bug: the process step
// became an action `hello`) says hi only when asked. The host's claim: it hears hi only after calling.

@TLAModel
struct Beeper {
    @Outputs
    enum Output: Hashable, Sendable {
        case hi
    }

    private(set) var greeted = false

    @Action mutating func ping() {
        outputs.hi()
    }

    @Process private static func run() async throws {
        try await hello()
    }

    @Step private mutating func hello() throws {
        greeted = true
        outputs.hi()
    }
}

@TLAModel
struct Host {
    @Linked var beeper = Beeper()
    private(set) var called = false
    private(set) var heard = false

    @Action mutating func call() throws {
        try #when(!called)
        called = true
        try $beeper.send(.ping)
    }

    @Outputs(of: \Self.$beeper)
    private mutating func beeperSaid(_ output: Beeper.Output) {
        switch output {
        case .hi: heard = true
        }
    }

    @Invariant var heardOnlyAfterCall: Bool { !heard || called }
}
