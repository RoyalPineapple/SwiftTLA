import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SimplePanel {
    @Outputs enum Output: Hashable, Sendable { case lit }

    @Owned private(set) var lamp = Lamp()

    @Action mutating func light() throws {
        try lamp.light()
        outputs.lit()
    }
}

@TLAModel
struct DetailedPanel {
    @Outputs enum Output: Hashable, Sendable { case lit }

    @Owned private(set) var lamp = Lamp()
    private(set) var uses = 0

    @Action mutating func light() throws {
        try lamp.light()
        outputs.lit()
        uses += 1
    }

    @Refinement var panel: SimplePanel { SimplePanel(lamp: lamp) }
}

@TLAModel
struct SimpleDispatch {
    @Linked var worker = Worker()
    private(set) var sent = false

    @Action mutating func post() throws {
        try #when(!sent)
        sent = true
        try $worker.send(.assign)
    }
}

@TLAModel
struct DetailedDispatch {
    @Linked var worker = Worker()
    private(set) var jobs = 0

    @Action mutating func post() throws {
        try #when(jobs == 0)
        jobs += 1
        try $worker.send(.assign)
    }

    @TLAName("Deliver") @Refinement(behavior: .initialAndNext)
    var deliver: SimpleDispatch { SimpleDispatch(worker: $worker, sent: jobs > 0) }

    @Refinement var wrong: SimpleDispatch { SimpleDispatch(worker: $worker, sent: false) }
}

@TLAModel
struct ReorderedTicks {
    @Owned private(set) var tally = TickTally(cap: 2)
    @Owned private(set) var ticker = TickSource(limit: 2)

    @Action mutating func tick() throws {
        try ticker.tick()
    }

    @Outputs(of: \Self.ticker)
    private mutating func tickerSaid(_ output: TickSource.Output) {
        switch output {
        case .ticked: tally.note()
        }
    }

    @Refinement var counter: CountedTicks { CountedTicks(ticks: 2, ticker: ticker, tally: tally) }
}
