import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ViewLassoCounter {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Fair(on: \Self.history) @Action mutating func advance() throws {
        try require(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Temporal var reachesEnd: TemporalProperty { .eventually(history == 2) }
    @Reachable var atEnd: Bool { history == 2 }
    @Reachable var atMiddle: Bool { history == 1 }
    @Invariant var beforeEnd: Bool { history < 2 }
    @StateView var phaseOnly: Int { phase }
    @StateView var includingHistory: Int { history }
}

@TLAModel
struct RepeatableViewedCycle {
    private(set) var phase: Int = 0
    private(set) var history: Int = 0

    @Fair(on: \Self.history) @Action mutating func advance() throws {
        try require(history < 2)
        phase = 1 - phase
        history = 1 - history
    }

    @Action mutating func abandon() throws {
        try require(history == 1)
        phase = 0
        history = 2
    }

    @Temporal var reachesEnd: TemporalProperty { .eventually(history == 2) }
    @StateView var phaseOnly: Int { phase }
}
