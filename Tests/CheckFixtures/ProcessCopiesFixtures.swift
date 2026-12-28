import SwiftTLA
import SwiftTLAMacros

/// Takes a job as an input and reports it finished from the second turn of its process.
@Fair @TLAModel
struct ShiftWorker {
    @Outputs enum Output: Hashable, Sendable { case finished }

    fileprivate(set) var jobs = 0

    @Action mutating func assign() {
        jobs += 1
    }

    @Process private static func run() async throws {
        try await start()
        try await finish()
    }

    @Step private mutating func start() throws {
        try #when(jobs > 0)
        jobs -= 1
    }

    @Step private mutating func finish() {
        outputs.finished()
    }
}

@TLAModel
struct OwnedShift {
    @Owned private(set) var workers: [MemberID<ShiftWorker>: ShiftWorker] = [:]
    private(set) var finished = 0

    @Action mutating func hire(_ id: MemberID<ShiftWorker>) throws {
        try #when(workers[id] == nil)
        workers[id] = ShiftWorker()
        workers[id]?.assign()
    }

    @Outputs(of: \Self.workers)
    private mutating func workerSaid(_ output: ShiftWorker.Output, from id: MemberID<ShiftWorker>) {
        switch output {
        case .finished:
            workers[id] = nil
            finished = 1
        }
    }
}

@TLAModel
struct LinkedShift {
    @Linked var workers: [MemberID<ShiftWorker>: ShiftWorker] = [:]
    private(set) var finished = 0

    @Action mutating func hire(_ id: MemberID<ShiftWorker>) throws {
        try #when($workers[id] == nil)
        $workers.insert(ShiftWorker(), forKey: id)
        try $workers[id]?.send(.assign)
    }

    @Outputs(of: \Self.$workers)
    private mutating func workerSaid(_ output: ShiftWorker.Output, from id: MemberID<ShiftWorker>) {
        switch output {
        case .finished:
            $workers.removeValue(forKey: id)
            finished = 1
        }
    }
}

/// The hire is fair and each worker's process is fair, so a finish comes.
@TLAModel
struct FairShift {
    @Owned private(set) var workers: [MemberID<ShiftWorker>: ShiftWorker] = [:]
    private(set) var finished = 0

    @Fair @Action mutating func hire(_ id: MemberID<ShiftWorker>) throws {
        try #when(finished == 0 && workers[id] == nil)
        workers[id] = ShiftWorker()
        workers[id]?.assign()
    }

    @Outputs(of: \Self.workers)
    private mutating func workerSaid(_ output: ShiftWorker.Output, from id: MemberID<ShiftWorker>) {
        switch output {
        case .finished:
            workers[id] = nil
            finished = 1
        }
    }

    @Temporal var done: TemporalProperty { .eventually(finished == 1) }
}

/// Counts the jobs reported finished.
@TLAModel
struct ShiftTally {
    fileprivate(set) var count = 0

    @Action mutating func record() {
        count += 1
    }
}

/// The worker's output from inside its process reaches the model's `@Outputs` method in the step that makes it, like
/// an action's output.
@TLAModel
struct Shift {
    @Owned private(set) var worker = ShiftWorker()
    @Owned private(set) var tally = ShiftTally()

    @Action mutating func assign() {
        worker.assign()
    }

    @Outputs(of: \Self.worker)
    private mutating func workerSaid(_ output: ShiftWorker.Output) {
        switch output {
        case .finished: tally.record()
        }
    }
}
