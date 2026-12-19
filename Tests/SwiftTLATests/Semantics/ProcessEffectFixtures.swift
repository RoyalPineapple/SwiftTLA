import SwiftTLA
import SwiftTLAMacros

// A step of a process requests outputs exactly like an action. The requests belong to the step that made them and
// are delivered after it.

@Effects enum JobEffect: Hashable, Sendable { case done(job: Int) }

/// Takes one job at a time from its inbox, and reports it done in the step after.
@Fair @TLAModel(effects: JobEffect.self)
struct JobWorker {
    private(set) var inbox: [Int] = []
    private(set) var current = 0

    @Action mutating func submit(@In(1...2) job: Int) throws {
        try #when(inbox.isEmpty)
        inbox.append(job)
    }

    @Process private static func run() async throws {
        while true {
            try await take()
            try await finish()
        }
    }

    @Step private mutating func take() throws {
        try #when(!inbox.isEmpty)
        current = inbox[0]
        inbox = Array(inbox.dropFirst())
    }

    @Step private mutating func finish() {
        effects.done(job: current)
        current = 0
    }
}

@Effects enum ShiftOut: Hashable, Sendable { case finished }

/// Takes a job as an input and reports it finished from the second turn of its process.
@TLAModel(effects: ShiftOut.self)
struct ShiftWorker {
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
        effects.finished()
    }
}

/// Counts the jobs reported finished.
@TLAModel
struct ShiftTally {
    fileprivate(set) var count = 0

    @Action mutating func record() {
        count += 1
    }
}

/// The worker's request from inside its process waits on the wire to the tally, like an action's request.
@TLAModel
struct Shift {
    @Child private(set) var worker = ShiftWorker()
    @Child private(set) var tally = ShiftTally()

    @Wiring var wires: Wires<Self> {
        Wire(\.worker, .finished, to: \.tally, .record)
        Passthrough(\.worker, .assign)
    }
}
