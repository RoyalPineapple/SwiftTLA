import SwiftTLA
import SwiftTLAMacros

// A model with a `@Process` is a member like any other. Its actions are inputs, which a wire delivers to; the turns of
// its process are inside steps, which only the system takes. `FlatOffice` is the same office written by hand as one
// model: the queue is a counter and the delivery an action of its own.

@Effects enum DispatchOut: Hashable, Sendable { case job }

/// Posts at most two jobs.
@TLAModel(effects: DispatchOut.self)
struct Dispatcher {
    fileprivate(set) var sent = 0

    @Action mutating func post() throws {
        try #when(sent < 2)
        sent += 1
        effects.job()
    }
}

/// Takes jobs as an input, and works one of them off in two turns of its process.
@Fair @TLAModel
struct Worker {
    fileprivate(set) var jobs = 0
    fileprivate(set) var done = 0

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
        done += 1
    }
}

/// The dispatcher's jobs wait on one wire to the worker, which holds both jobs. The worker's turns are inside steps 2
/// and 3.
@TLAModel
struct Office {
    @Owned private(set) var dispatcher = Dispatcher()
    @Owned private(set) var worker = Worker()

    @Wiring var wires: Wires<Self> {
        Wire(\.dispatcher, .job, to: \.worker, .assign, capacity: 2)
        Passthrough(\.dispatcher, .post)
    }

    /// A claim reads where the member's process stands, like any of its state.
    @Invariant var finishedOnlyWhenDone: Bool { worker.position != .finished || worker.done == 1 }
    @Reachable var workerFinished: Bool { worker.position == .finished }
}

/// The office by hand: the wire's queue is `waiting`, its delivery is `deliver`, and the worker's process is the
/// model's own. The dispatcher posts at most two jobs, so the queue never holds more than the wire's capacity, 2.
@TLAModel
struct FlatOffice {
    private(set) var sent = 0
    private(set) var waiting = 0
    private(set) var jobs = 0
    private(set) var done = 0

    @Action mutating func post() throws {
        try #when(sent < 2)
        sent += 1
        waiting += 1
    }

    @Action mutating func deliver() throws {
        try #when(waiting > 0)
        waiting -= 1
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
        done += 1
    }
}

/// A wired model that holds the worker and passes its input through. The worker's turns are the desk's inside steps.
@TLAModel
struct WorkDesk {
    @Owned private(set) var worker = Worker()

    @Wiring var wires: Wires<Self> {
        Passthrough(\.worker, .assign)
    }
}

/// The office with the worker one wall further in: the same states and steps as `Office`.
@TLAModel
struct NestedOffice {
    @Owned private(set) var dispatcher = Dispatcher()
    @Owned private(set) var desk = WorkDesk()

    @Wiring var wires: Wires<Self> {
        Wire(\.dispatcher, .job, to: \.desk, .assign, capacity: 2)
        Passthrough(\.dispatcher, .post)
    }

    @Invariant var finishedOnlyWhenDone: Bool { desk.worker.position != .finished || desk.worker.done == 1 }
}
