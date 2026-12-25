import SwiftTLA
import SwiftTLAMacros

/// A member whose process takes two silent steps and stops.
@TLAModel
struct Walker {
    private(set) var s = 0
    @Process private static func run() async throws {
        try await a()
        try await b()
    }
    @Step private mutating func a() { s = 1 }
    @Step private mutating func b() { s = 2 }
}

/// Holder whose input refuses (before any write) once the walker is done.
@TLAModel
struct WalkHall {
    @Owned private(set) var w = Walker()
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(w.s == 1)
        n += 1
    }
}

/// Holder of a member that says then walks silently; input refuses.
@TLAModel
struct SayWalk {
    @Outputs enum Output: Hashable, Sendable { case said }
    private(set) var s = 0
    @Process private static func run() async throws {
        try await a()
        try await b()
    }
    @Step private mutating func a() { s = 1; outputs.said() }
    @Step private mutating func b() { s = 2 }
}

@TLAModel
struct SayHall {
    @Owned private(set) var w = SayWalk()
    private(set) var heard = 0
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(w.s == 1)
        n += 1
    }
    @Outputs(of: \Self.w)
    private mutating func wSaid(_ o: SayWalk.Output) {
        switch o { case .said: heard += 1 }
    }
}

/// Member whose process cycles through two states forever, saying nothing.
@TLAModel
struct UpDown {
    private(set) var x = 0
    @Process private static func run() async throws {
        while true {
            try await up()
            try await down()
        }
    }
    @Step private mutating func up() { x = 1 }
    @Step private mutating func down() { x = 0 }
}

/// Holder: the check never lets `press` run (the member is never idle).
@TLAModel
struct Panel2 {
    @Owned private(set) var u = UpDown()
    private(set) var n = 0
    @Action mutating func press() throws {
        try #when(n < 1)
        n += 1
    }
    @Invariant var neverPressed: Bool { n == 0 }
}

/// Single model with the same silent cycle and an input.
@TLAModel
struct SoloCycle {
    private(set) var x = 0
    private(set) var n = 0
    @Process private static func run() async throws {
        while true {
            try await up()
            try await down()
        }
    }
    @Step private mutating func up() { x = 1 }
    @Step private mutating func down() { x = 0 }
    @Action mutating func press() throws {
        try #when(n < 1)
        n += 1
    }
}

@TLAModel
struct Busy {
    @Outputs enum Output: Hashable, Sendable { case moved(x: Int) }
    private(set) var x = 0
    private(set) var y = 0
    private(set) var budget = 0
    @Process private static func run() async throws { while true { try await drift() } }
    @Step private mutating func drift() throws {
        try #when(budget > 0)
        budget -= 1
        x = (x + 1) % 4
        outputs.moved(x: x)
    }
    @Action mutating func fuel() throws {
        try #when(budget < 2)
        budget += 1
    }
    @Action mutating func flip() throws {
        try #when(y < 3)
        y += 1
    }
}

/// Single model: process step + input. Sending the step as an input must be refused, unchanged.
@TLAModel
struct SoloCounter {
    private(set) var value = 0
    private(set) var pokes = 0
    @Process private static func count() async throws { while try await advance() {} }
    @Step private mutating func advance() -> Bool {
        if value == 3 { return false }
        value += 1
        return true
    }
    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
    }
}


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

@TLAModel
struct Job2 {
    @Outputs enum Output: Hashable, Sendable { case began, ended }
    private(set) var step = 0
    @Action mutating func go() throws {
        try #when(step == 0)
        step = 1
        outputs.began()
    }
    @Action mutating func stop() throws {
        try #when(step == 1)
        step = 2
        outputs.ended()
    }
}

/// A copies holder whose output method only says and removes.
@TLAModel
struct Board {
    @Outputs enum Output: Hashable, Sendable { case saw }
    @Owned private(set) var jobs: [MemberID<Job2>: Job2] = [:]
    @Action mutating func add(_ id: MemberID<Job2>) throws {
        try #when(jobs[id] == nil)
        jobs[id] = Job2()
    }
    @Outputs(of: \Self.jobs)
    private mutating func jobSaid(_ output: Job2.Output, from id: MemberID<Job2>) {
        switch output {
        case .began: outputs.saw()
        case .ended: jobs[id] = nil
        }
    }
}

@TLAModel
struct Job3 {
    @Outputs enum Output: Hashable, Sendable { case began, ended }
    private(set) var step = 0
    @Process private static func run() async throws {
        try await begin()
        try await end()
    }
    @Step private mutating func begin() { step = 1; outputs.began() }
    @Step private mutating func end() { step = 2; outputs.ended() }
}

/// A copies holder whose output method only says and removes, with copies that speak on their own.
@TLAModel
struct Board3 {
    @Outputs enum Output: Hashable, Sendable { case saw }
    @Owned private(set) var jobs: [MemberID<Job3>: Job3] = [:]
    @Action mutating func add(_ id: MemberID<Job3>) throws {
        try #when(jobs[id] == nil)
        jobs[id] = Job3()
    }
    @Outputs(of: \Self.jobs)
    private mutating func jobSaid(_ output: Job3.Output, from id: MemberID<Job3>) {
        switch output {
        case .began: outputs.saw()
        case .ended: jobs[id] = nil
        }
    }
}
