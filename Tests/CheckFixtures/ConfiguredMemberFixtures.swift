import SwiftTLA
import SwiftTLAMacros

/// A ticker that ticks up to its configured limit. Swift's memberwise init builds it: `TickSource(limit: 2)`.
@TLAModel
struct TickSource {
    @Outputs
    enum Output {
        case ticked
    }

    let limit: Int
    private(set) var count = 0

    @Action mutating func tick() throws {
        try #when(count < limit)
        count += 1
        outputs.ticked()
    }
}

/// A tally with an init of its own, which sets where it starts.
@TLAModel
struct TickTally {
    let cap: Int
    private(set) var seen: Int

    init(cap: Int) {
        self.cap = cap
        seen = 0
    }

    /// Its holder calls it when the ticker ticks, after the tick: it cannot say no there, and the ticker's limit keeps
    /// it within its cap.
    @Action mutating func note() {
        seen += 1
    }

    @Invariant var withinCap: Bool { seen <= cap }
}

/// A model with members and a configuration: its init builds both members from it.
@TLAModel
struct CountedTicks {
    let ticks: Int
    @Owned private(set) var ticker: TickSource
    @Owned private(set) var tally: TickTally

    init(ticks: Int) {
        self.ticks = ticks
        ticker = TickSource(limit: ticks)
        tally = TickTally(cap: ticks)
    }

    @Action mutating func tick() throws {
        try ticker.tick()
    }

    @Outputs(of: \Self.ticker)
    private mutating func tickerSaid(_ output: TickSource.Output) {
        switch output {
        case .ticked: tally.note()
        }
    }

    @Invariant var tallyFollows: Bool { tally.seen <= ticker.count && ticker.count <= ticks }
}

/// Members built with literal configurations, in the declarations.
@TLAModel
struct LiteralTicks {
    @Owned private(set) var ticker = TickSource(limit: 2)
    @Owned private(set) var tally = TickTally(cap: 2)

    @Action mutating func tick() throws {
        try ticker.tick()
    }

    @Outputs(of: \Self.ticker)
    private mutating func tickerSaid(_ output: TickSource.Output) {
        switch output {
        case .ticked: tally.note()
        }
    }
}

@TLAModel
struct ProjectedTicks {
    let limit: Int
    @Owned private(set) var ticker: TickSource

    init(limit: Int) {
        self.limit = limit
        ticker = TickSource(limit: limit + 1)
    }

    @Action mutating func tick() throws { try ticker.tick() }

    @Outputs(of: \Self.ticker)
    private mutating func tickerSaid(_ output: TickSource.Output) {
        switch output {
        case .ticked: break
        }
    }

    @Invariant var withinLimit: Bool { ticker.count <= limit + 1 }
}
