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

@TLAModel
struct ScheduledWorker {
    @Outputs enum Output: Hashable, Sendable { case ran(first: Bool) }
    private(set) var ready = false
    private(set) var first = false

    @Action mutating func arm(first: Bool) {
        ready = true
        self.first = first
    }

    @Fair(.strong) @Process private static func run() async throws {
        while true {
            try await report()
        }
    }

    @Step private mutating func report() throws {
        try #when(ready)
        ready = false
        outputs.ran(first: first)
    }
}

@TLAModel
struct ScheduledShift {
    @Owned private(set) var workers: [MemberID<ScheduledWorker>: ScheduledWorker] = [:]
    private(set) var reports: [Bool] = []

    @Action mutating func hire(_ id: MemberID<ScheduledWorker>) throws {
        try #when(workers[id] == nil)
        workers[id] = ScheduledWorker()
    }

    @Action mutating func end(_ id: MemberID<ScheduledWorker>) throws {
        try #when(workers[id] != nil)
        workers[id] = nil
    }

    @Action mutating func solo(_ id: MemberID<ScheduledWorker>) throws {
        try #when(workers[id] != nil)
        reports = []
        workers[id]?.arm(first: true)
    }

    @Action mutating func race(_ left: MemberID<ScheduledWorker>, _ right: MemberID<ScheduledWorker>) throws {
        try #when(left != right && workers[left] != nil && workers[right] != nil)
        reports = []
        workers[left]?.arm(first: true)
        workers[right]?.arm(first: false)
    }

    @Outputs(of: \Self.workers)
    private mutating func workerSaid(_ output: ScheduledWorker.Output, from id: MemberID<ScheduledWorker>) {
        switch output {
        case .ran(let first): reports.append(first)
        }
    }
}
