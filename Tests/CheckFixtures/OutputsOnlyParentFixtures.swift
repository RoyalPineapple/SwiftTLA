import SwiftTLA
import SwiftTLAMacros

/// Arrives and then leaves, each in a turn of its process. The arrival is an output.
@TLAModel
struct Arrival {
    @Outputs enum Output: Hashable, Sendable { case arrived }

    private(set) var moves = 0

    @Process private static func run() async throws {
        try await arrive()
        try await leave()
    }

    @Step private mutating func arrive() {
        moves += 1
        outputs.arrived()
    }

    @Step private mutating func leave() { moves += 1 }
}

/// A model with no state and no actions of its own: its `@Outputs(of:)` method announces each arrival as an output of
/// its own. The arrival is owned, so the announcement leaves in the turn that makes the arrival.
/// States: moves = 0, 1, 2. Three.
@TLAModel
struct OwnedAnnouncer {
    @Outputs enum Output: Hashable, Sendable { case announced }

    @Owned private(set) var arrival = Arrival()

    @Outputs(of: \Self.arrival)
    private mutating func arrivalSaid(_ output: Arrival.Output) {
        switch output {
        case .arrived: outputs.announced()
        }
    }
}

/// The same announcer with the arrival linked: the arrival waits in its outbox until the announcer takes it, in a step
/// of its own. States, as (moves, waiting): (0, no) (1, yes) (1, no) (2, yes) (2, no). Five, with five steps: the
/// arrival; then the announcement or the leaving, in either order.
@TLAModel
struct LinkedAnnouncer {
    @Outputs enum Output: Hashable, Sendable { case announced }

    @Linked var arrival = Arrival()

    @Outputs(of: \Self.$arrival)
    private mutating func arrivalSaid(_ output: Arrival.Output) {
        switch output {
        case .arrived: outputs.announced()
        }
    }
}
