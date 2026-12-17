import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RetryFairnessFamily {
    var pulsing: Set<Int> = []
    var finished: Set<Int> = []
    var workers: ClosedRange<Int> { 1...2 }

    @Process("RetryFamily")
    static func serve(@In(\Self.workers) worker: Int) async throws {
        try await attempt(worker)
    }

    mutating func attempt(_ worker: Int) throws -> Progress<Void> {
        let choice = try oneOf(0...1)
        if choice == 1 {
            pulsing.insert(worker)
            finished.insert(worker)
            return .completed()
        } else {
            if pulsing.contains(worker) {
                pulsing.remove(worker)
            } else {
                pulsing.insert(worker)
            }
            return .pending
        }
    }

    @Fairness var globalScheduling: FairnessRule<Action> { .weak(.next) }
    @Fairness var memberScheduling: FairnessRule<Action> { .weakForEachProcess(excluding: []) }
    @Fairness var globalOnly: FairnessRule<Action> { .excluding([.attempt]) }

    @Temporal("RightPulses") var rightPulses: TemporalProperty { .eventually(pulsing.contains(2)) }
    @Temporal("AllFinish") var allFinish: TemporalProperty {
        .eventually(workers.allSatisfy { worker in isFinished(of: worker) })
    }
}

@TLAModel
struct IntermittentRetryFairness {
    @TLADomain(IntRange(0, through: 1)) let strong: Int

    var eligible = false
    var completed = false

    @Process("IntermittentRetry")
    static func serve() async throws {
        try await retry()
    }

    mutating func retry() -> Progress<Void> {
        if completed {
            return .completed()
        } else {
            eligible = !eligible
            return .pending
        }
    }

    @Action("finishWeak", fairness: .weak)
    mutating func finishWeak() throws {
        try require(strong == 0 && eligible && !completed)
        completed = true
    }

    @Action("finishStrong", fairness: .strong)
    mutating func finishStrong() throws {
        try require(strong == 1 && eligible && !completed)
        completed = true
    }

    @Fairness var retryScheduling: FairnessRule<Action> { .weak(.retry) }
    @Temporal("Finishes") var finishes: TemporalProperty { .eventually(isFinished) }
}
