import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ViewLassoCounter {
    var phase: Int = 0
    var history: Int = 0

    @Action("advance", fairness: .weak, on: \Self.history) mutating func advance() {
        require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Temporal("reachesEnd") var reachesEnd: TemporalProperty { .eventually(history == 2) }
    @Reachable("atEnd") var atEnd: Bool { history == 2 }
    @Reachable("atMiddle") var atMiddle: Bool { history == 1 }
    @Invariant("beforeEnd") var beforeEnd: Bool { history < 2 }
    @StateView("phaseOnly") var phaseOnly: Int { phase }
    @StateView("includingHistory") var includingHistory: Int { history }
}

@TLAModel
struct RepeatableViewedCycle {
    var phase: Int = 0
    var history: Int = 0

    @Action("advance", fairness: .weak, on: \Self.history) mutating func advance() {
        require(history < 2)
        phase = 1 - phase
        history = 1 - history
    }

    @Action("abandon") mutating func abandon() {
        require(history == 1)
        phase = 0
        history = 2
    }

    @Temporal("reachesEnd") var reachesEnd: TemporalProperty { .eventually(history == 2) }
    @StateView("phaseOnly") var phaseOnly: Int { phase }
}

/// The concrete loop is (2, 1) → (1, 1) → (2, 1). Identity by phase merges (1, 1) with the terminal (1, 0),
/// which breadth-first search reaches one step earlier.
@TLAModel
struct CycleHiddenByView {
    var phase: Int = 0
    var lane: Int = 0

    @Action("finish", fairness: .weak) mutating func finish() {
        require(phase == 0)
        phase = 1
    }

    @Action("enter", fairness: .weak) mutating func enter() {
        require(phase == 0)
        phase = 2
        lane = 1
    }

    @Action("turn", fairness: .weak) mutating func turn() {
        require(lane == 1)
        phase = 3 - phase
    }

    @Temporal("finishes") var finishes: TemporalProperty { .eventually(phase == 1 && lane == 0) }
    @StateView("phaseOnly") var phaseOnly: Int { phase }
}
