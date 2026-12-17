import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProjectedProgress {
    struct Position: Hashable, Sendable {
        var progress: Int
        var noise: Int
    }

    var position: Position = Position(progress: 0, noise: 0)

    @Action("toggle") mutating func toggle() {
        position.noise = 1 - position.noise
    }

    @Action("advance") mutating func advance() throws {
        try require(position.progress == 0)
        position.progress = 1
    }

    @Fairness var weakProgress: FairnessRule<Action> { .weak(.next, on: position.progress) }
    @Fairness var strongProgress: FairnessRule<Action> { .strong(.next, on: position.progress) }
    @Fairness var keepNoise: FairnessRule<Action> { .weak(.next, preserving: position.noise) }
    @Temporal("Complete") var complete: TemporalProperty { .eventually(position.progress == 1) }
}

@TLAModel
struct ProjectedStuttering {
    var progress: Int = 0
    var noise: Int = 0

    @Action("toggle", fairness: .weak, on: \Self.progress) mutating func toggle() {
        noise = 1 - noise
    }

    @Temporal("Changed") var changed: TemporalProperty { .eventually(noise == 1) }
}

// One action carries one fairness, so strong fairness on the same unchanged projection is its own model.
@TLAModel
struct StronglyProjectedStuttering {
    var progress: Int = 0
    var noise: Int = 0

    @Action("toggle", fairness: .strong, on: \Self.progress) mutating func toggle() {
        noise = 1 - noise
    }

    @Temporal("Changed") var changed: TemporalProperty { .eventually(noise == 1) }
}
