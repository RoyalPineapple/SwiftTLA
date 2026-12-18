import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProjectedProgress {
    struct Position: Hashable, Sendable {
        var progress: Int
        var noise: Int
    }

    private(set) var position: Position = Position(progress: 0, noise: 0)

    @Action mutating func toggle() {
        position.noise = 1 - position.noise
    }

    @Action mutating func advance() throws {
        try require(position.progress == 0)
        position.progress = 1
    }

    @Fairness var weakProgress: FairnessRule<Action> { .weak(.next, on: position.progress) }
    @Fairness var strongProgress: FairnessRule<Action> { .strong(.next, on: position.progress) }
    @Fairness var keepNoise: FairnessRule<Action> { .weak(.next, preserving: position.noise) }
    @TLAName("Complete") @Temporal var complete: TemporalProperty { .eventually(position.progress == 1) }
}

@TLAModel
struct ProjectedStuttering {
    private(set) var progress: Int = 0
    private(set) var noise: Int = 0

    @Fair(on: \Self.progress) @Action mutating func toggle() {
        noise = 1 - noise
    }

    @TLAName("Changed") @Temporal var changed: TemporalProperty { .eventually(noise == 1) }
}

// One action carries one fairness, so strong fairness on the same unchanged projection is its own model.
@TLAModel
struct StronglyProjectedStuttering {
    private(set) var progress: Int = 0
    private(set) var noise: Int = 0

    @Fair(.strong, on: \Self.progress) @Action mutating func toggle() {
        noise = 1 - noise
    }

    @TLAName("Changed") @Temporal var changed: TemporalProperty { .eventually(noise == 1) }
}
