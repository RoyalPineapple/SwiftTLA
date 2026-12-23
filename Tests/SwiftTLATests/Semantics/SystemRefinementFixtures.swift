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
    private mutating func tickerSaid(_ output: TickSource.Output) throws {
        switch output {
        case .ticked: try tally.note()
        }
    }

    @Refinement var counter: CountedTicks { CountedTicks(ticks: 2, ticker: ticker, tally: tally) }
}

@TLAModel
struct PairedLamps {
    @Linked(capacity: 2) var lamps: [MemberID<Lamp>: Lamp] = [:]

    @Action mutating func pair(_ id: MemberID<Lamp>) throws {
        try #when($lamps[id] == nil)
        $lamps.insert(Lamp(), forKey: id)
        try $lamps[id]?.send(.light)
    }

    @Refinement(behavior: .initialAndNext)
    var lighting: LinkedLamps { LinkedLamps(lamps: $lamps) }
}

@TLAModel
struct FiniteJob {
    private(set) var done = false
    @Process private static func run() async throws { try await finish() }
    @Step private mutating func finish() { done = true }
}

@TLAModel
struct SingleJob {
    @Owned private(set) var worker = FiniteJob()
}

@TLAModel
struct PairedJobs {
    @Owned private(set) var worker = FiniteJob()
    @Owned private(set) var other = FiniteJob()

    @Refinement(behavior: .initialAndNext)
    var second: SingleJob { SingleJob(worker: (self.other)) }
}
