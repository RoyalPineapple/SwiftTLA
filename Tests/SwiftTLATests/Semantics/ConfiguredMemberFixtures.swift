import SwiftTLA
import SwiftTLAMacros

/// A ticker that ticks up to its configured limit. Swift's memberwise init builds it: `TickSource(limit: 2)`.
@TLAModel(effects: TickSourceOut.self)
struct TickSource {
    let limit: Int
    private(set) var count = 0

    @Action mutating func tick() throws {
        try #when(count < limit)
        count += 1
        effects.ticked()
    }
}

@Effects
enum TickSourceOut {
    case ticked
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

    @Action mutating func note() throws {
        try #when(seen < cap)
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
    private mutating func tickerSaid(_ output: TickSourceOut) throws {
        switch output {
        case .ticked: try tally.note()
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
    private mutating func tickerSaid(_ output: TickSourceOut) throws {
        switch output {
        case .ticked: try tally.note()
        }
    }
}
