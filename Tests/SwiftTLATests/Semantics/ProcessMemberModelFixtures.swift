import SwiftTLA
import SwiftTLAMacros

// A model with a `@Process` is a member like any other. Its actions are inputs, which the model holding it calls; the
// turns of its process are inside steps, which only the model holding it takes. `FlatOffice` is the same office
// written by hand as one model.

@Outputs enum DispatchOut: Hashable, Sendable { case job }

/// Posts at most two jobs.
@TLAModel(outputs: DispatchOut.self)
struct Dispatcher {
    fileprivate(set) var sent = 0

    @Action mutating func post() throws {
        try #when(sent < 2)
        sent += 1
        outputs.job()
    }
}

/// Takes jobs as an input, and works one of them off in two turns of its process.
@TLAModel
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

/// The dispatcher's job is assigned to the worker inside the step of the post. The worker's turns are inside steps 1
/// and 2.
@TLAModel
struct Office {
    @Owned private(set) var dispatcher = Dispatcher()
    @Owned private(set) var worker = Worker()

    @Action mutating func post() throws {
        try dispatcher.post()
    }

    @Outputs(of: \Self.dispatcher)
    private mutating func dispatcherSaid(_ output: DispatchOut) {
        switch output {
        case .job: worker.assign()
        }
    }

    /// A claim reads where the member's process stands, like any of its state.
    @Invariant var finishedOnlyWhenDone: Bool { worker.position != .finished || worker.done == 1 }
    @Reachable var workerFinished: Bool { worker.position == .finished }
}

/// The office by hand: a post hands the worker its job at once, and the worker's process is the model's own.
@TLAModel
struct FlatOffice {
    private(set) var sent = 0
    private(set) var jobs = 0
    private(set) var done = 0

    @Action mutating func post() throws {
        try #when(sent < 2)
        sent += 1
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

/// A model that holds the worker and forwards its input. The worker's turns are the desk's inside steps.
@TLAModel
struct WorkDesk {
    @Owned private(set) var worker = Worker()

    @Action mutating func assign() {
        worker.assign()
    }
}

/// The office with the worker one wall further in: the same states and steps as `Office`.
@TLAModel
struct NestedOffice {
    @Owned private(set) var dispatcher = Dispatcher()
    @Owned private(set) var desk = WorkDesk()

    @Action mutating func post() throws {
        try dispatcher.post()
    }

    @Outputs(of: \Self.dispatcher)
    private mutating func dispatcherSaid(_ output: DispatchOut) {
        switch output {
        case .job: desk.assign()
        }
    }

    @Invariant var finishedOnlyWhenDone: Bool { desk.worker.position != .finished || desk.worker.done == 1 }
}

// A model that holds members may also have a process of its own. Its turns are steps of the holder, and a turn may
// call a member's action, as an action of the holder may.

/// Assigns the worker two jobs, one in each turn of its own process.
@TLAModel
struct Foreman {
    @Owned private(set) var worker = Worker()
    private(set) var assigned = 0

    @Process private static func run() async throws {
        try await assignOne()
        try await assignOne()
    }

    @Step private mutating func assignOne() {
        assigned += 1
        worker.assign()
    }
}

/// The same foreman with its process written as an instance method.
@TLAModel
struct InstanceForeman {
    @Owned private(set) var worker = Worker()
    private(set) var assigned = 0

    @Process private mutating func run() async throws {
        try await assignOne()
        try await assignOne()
    }

    @Step private mutating func assignOne() {
        assigned += 1
        worker.assign()
    }
}

/// A holder whose own process never touches its member.
@TLAModel
struct TallyDesk {
    @Owned private(set) var worker = Worker()
    private(set) var ticks = 0

    @Process private static func run() async throws {
        try await tick()
        try await tick()
    }

    @Step private mutating func tick() {
        ticks += 1
    }
}
