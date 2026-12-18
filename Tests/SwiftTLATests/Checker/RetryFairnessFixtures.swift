import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAModel
struct RetryFairnessFamily {
    private(set) var pulsing: Set<Int> = []
    private(set) var finished: Set<Int> = []
    var workers: ClosedRange<Int> { 1...2 }

    @Fair @Process("RetryFamily")
    private static func serve(@In(\Self.workers) worker: Int) async throws {
        try await attempt(worker)
    }

    private mutating func attempt(_ worker: Int) throws -> Progress<Void> {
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

    @Fairness var globalOnly: FairnessRule<Action> { .excluding([.attempt]) }

    @Temporal("RightPulses") var rightPulses: TemporalProperty { .eventually(pulsing.contains(2)) }
    @Temporal("AllFinish") var allFinish: TemporalProperty {
        .eventually(workers.allSatisfy { worker in position[worker] == .finished })
    }
}

@TLAModel
struct IntermittentRetryFairness {
    @TLADomain(IntRange(0, through: 1)) let strong: Int

    private(set) var eligible = false
    private(set) var completed = false

    @Process("IntermittentRetry")
    private static func serve() async throws {
        try await retry()
    }

    private mutating func retry() -> Progress<Void> {
        if completed {
            return .completed()
        } else {
            eligible = !eligible
            return .pending
        }
    }

    @Fair @Action("finishWeak")
    mutating func finishWeak() throws {
        try require(strong == 0 && eligible && !completed)
        completed = true
    }

    @Fair(.strong) @Action("finishStrong")
    mutating func finishStrong() throws {
        try require(strong == 1 && eligible && !completed)
        completed = true
    }

    @Fairness var retryScheduling: FairnessRule<Action> { .weak(.retry) }
    @Temporal("Finishes") var finishes: TemporalProperty { .eventually(position == .finished) }
}
