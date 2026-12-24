import SwiftTLA
import SwiftTLAMacros

// Nesting, and a door whose room depends on state the stand-in drops. The logger forwards each note to its own
// linked spinner and says `tick`. The spinner has no outputs, so the stand-in drops it and the send: the real
// logger's `note` waits while the spinner's door is full, the stand-in's never does. The spinner's process can
// always run, to see whether that keeps it from taking its door. (A first version sent from a process step of the
// logger; the gate refuses that: "A process of a model with members cannot reach them yet".)

@TLAModel
struct Spinner {
    private(set) var turned = false

    @Action mutating func log() {
    }

    @Process private static func spin() async throws {
        while true {
            try await turn()
        }
    }

    @Step private mutating func turn() {
        turned = !turned
    }
}

@TLAModel
struct Logger {
    @Outputs
    enum Output: Hashable, Sendable {
        case tick
    }

    @Linked var spinner = Spinner()

    @Action mutating func note() throws {
        try $spinner.send(.log)
        outputs.tick()
    }
}

@TLAModel
struct App {
    @Linked var logger = Logger()
    private(set) var notes = 0
    private(set) var ticks = 0

    @Fair @Action mutating func note() throws {
        try #when(notes < 2)
        notes += 1
        try $logger.send(.note)
    }

    @Outputs(of: \Self.$logger)
    private mutating func loggerSaid(_ output: Logger.Output) {
        switch output {
        case .tick: ticks += 1
        }
    }

    @Eventually var twoTicks: Bool { ticks == 2 }
}
