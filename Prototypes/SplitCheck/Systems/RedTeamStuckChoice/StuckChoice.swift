import SwiftTLA
import SwiftTLAMacros

// Attack on liveness: the stand-in keeps the beat's fairness, but the real beat can never run. Its `#oneOf` picks
// from `slots`, which is empty; the pick only steers a write to a dropped field, so the stand-in drops `slots`,
// `marked`, the `if` and the `let`. No `#when` was removed, so the rules record no liveness fallback.

@TLAModel
struct Logger {
    @Outputs
    enum Output: Hashable, Sendable {
        case tick
    }

    private(set) var slots: [Bool] = []
    private(set) var marked = false

    @Action mutating func poke() {
    }

    @Process private static func run() async throws {
        while true {
            try await beat()
        }
    }

    @Step private mutating func beat() throws {
        let slot = try #oneOf(slots)
        if slot {
            marked = true
        }
        outputs.tick()
    }
}

@TLAModel
struct App {
    @Linked var logger = Logger()
    private(set) var ticks = 0

    @Action mutating func poke() throws {
        try $logger.send(.poke)
    }

    @Outputs(of: \Self.$logger)
    private mutating func loggerSaid(_ output: Logger.Output) {
        switch output {
        case .tick:
            if ticks < 2 {
                ticks += 1
            }
        }
    }

    /// Violated in full (the beat never runs); held against the stand-in, whose beat is fair and always enabled.
    @Eventually var twoTicks: Bool { ticks == 2 }
}
