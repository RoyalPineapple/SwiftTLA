import SwiftTLA
import SwiftTLAMacros

// Attack on soundness step 1 through timing (the quiet rule).
// The echo answers every ping. Its worker step runs only while `busy`, which nothing ever sets. `busy` never leaves
// the echo, so the stand-in drops it and removes the step's `#when(busy)`: the stand-in's worker can always run.
// If a linked member took a message only when quiet, the stand-in would never take the ping. Result: not broken.
// A linked member takes a message between two of its process steps (SystemMachine `_systemSteps(for:)`: "it does
// not wait for the system to be quiet"); only the outermost model's own inputs wait.

@TLAModel
struct Echo {
    @Outputs
    enum Output: Hashable, Sendable {
        case pong
    }

    private(set) var busy = false

    @Action mutating func ping() {
        outputs.pong()
    }

    @Process private static func work() async throws {
        while true {
            try await settle()
        }
    }

    @Step private mutating func settle() throws {
        try #when(busy)
        busy = false
    }
}

@TLAModel
struct Caller {
    @Linked var echo = Echo()
    private(set) var sent = false
    private(set) var heard = false

    @Action mutating func call() throws {
        try #when(!sent)
        sent = true
        try $echo.send(.ping)
    }

    @Outputs(of: \Self.$echo)
    private mutating func echoSaid(_ output: Echo.Output) {
        switch output {
        case .pong: heard = true
        }
    }

    /// Planted: the echo does answer, so this is violated in full.
    @Invariant var neverHearsPong: Bool { !heard }

    // `@Invariant var neverIdle: Bool { !isIdle }` would attack through `isIdle` (the stand-in's worker can always run,
    // so the stand-in is never idle), but the SwiftTLAGate build plugin refuses `isIdle` in a claim: "`isIdle` is not
    // a property, parameter or `let` of this model." (a library finding; the docs allow it).
}
