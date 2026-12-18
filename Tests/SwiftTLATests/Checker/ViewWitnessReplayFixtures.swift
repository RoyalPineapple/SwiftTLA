import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ViewLassoCounter {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Fair(on: \Self.history) @Action("advance") mutating func advance() throws {
        try require(history < 2)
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
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Fair(on: \Self.history) @Action("advance") mutating func advance() throws {
        try require(history < 2)
        phase = 1 - phase
        history = 1 - history
    }

    @Action("abandon") mutating func abandon() throws {
        try require(history == 1)
        phase = 0
        history = 2
    }

    @Temporal("reachesEnd") var reachesEnd: TemporalProperty { .eventually(history == 2) }
    @StateView("phaseOnly") var phaseOnly: Int { phase }
}
