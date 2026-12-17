/// A model whose processes are its own async functions.
///
/// A process function awaits one turn after another. Each turn is a synchronous method of the model, and a check
/// runs it like an action: on a copy of the state, kept when it returns. The function itself only orders the turns.
/// It is static, so it cannot read or write the state, and it declares no local variable. A process is then fully
/// described by the await it waits at, the procedure calls around that await and their arguments.
public protocol DirectProcessModel: DirectModel {
    associatedtype ProcessID: Hashable & Sendable

    /// The names of the turns that the process functions await.
    static var turns: [String] { get }

    /// The processes of this model.
    var processIDs: [ProcessID] { get }

    /// Where each process waits.
    var control: ProcessControl { get set }

    /// Calls the authored process function for `process`.
    static func run(_ process: ProcessID) async throws

    /// Calls the authored method of the turn at `index` of `turns` with the arguments that the process function
    /// gave it at the await.
    mutating func turn(_ index: Int, with arguments: ProcessValue) throws -> TurnOutcome
}

/// The order of each process's turns, observed by running the model's own process functions.
///
/// It grows as a check or a machine meets a turn result that it has not followed yet: the process function runs
/// once more, fed the way to that await and the new result, and the await it stops at is kept.
public struct ProcessControlGraph: Sendable {
    @usableFromInline
    struct Step: Hashable, Sendable {
        @usableFromInline let process: Int
        @usableFromInline let position: ProcessPosition
        @usableFromInline let result: ProcessValue

        @usableFromInline
        init(process: Int, position: ProcessPosition, result: ProcessValue) {
            self.process = process
            self.position = position
            self.result = result
        }
    }

    /// Where a step leads. Most steps lead to one position. A step after which the process function reads the
    /// state, for the argument of a procedure call, leads to one position for each value it can read.
    @usableFromInline
    indirect enum Continuation: Sendable {
        case position(ProcessPosition)
        case reading(@Sendable (any Sendable) -> ProcessValue, [ProcessValue: Continuation])
    }

    /// A step that the graph has not followed, with the state after the turn of the step.
    @usableFromInline
    struct Unobserved: Error {
        @usableFromInline let step: Step
        @usableFromInline let state: any Sendable

        @usableFromInline
        init(step: Step, state: any Sendable) {
            self.step = step
            self.state = state
        }
    }

    private struct Place: Hashable, Sendable {
        let process: Int
        let position: ProcessPosition
    }

    @usableFromInline var continuations: [Step: Continuation] = [:]
    @usableFromInline var contexts: [ProcessContext] = []
    private var contextNumbers: [ProcessContext: Int] = [:]
    /// What to feed a run of the process function so that it arrives at each known position.
    private var ways: [Place: [ProcessValue]] = [:]
    /// How many times a process function ran to find this graph.
    public private(set) var observedRuns = 0

    /// The graph that the current task's check or machine follows.
    @TaskLocal @usableFromInline static var current: ProcessControlGraph?

    public init() {}

    /// The first await of each process of `model`.
    public mutating func starts<Model: DirectProcessModel>(of model: Model) async throws -> [ProcessPosition] {
        var starts: [ProcessPosition] = []
        for process in model.processIDs.indices {
            let (position, readings) = try await reach(model, process: process, feeding: [])
            remember(position, ofProcess: process, reachedBy: readings.map(\.value))
            starts.append(position)
        }
        return starts
    }

    /// Follows `unobserved` by one more run of the process function of `Model`.
    @usableFromInline
    mutating func observe<Model: DirectProcessModel>(_ unobserved: Unobserved, of type: Model.Type) async throws {
        guard let model = unobserved.state as? Model else { preconditionFailure("A check follows the steps of its own model.") }
        let step = unobserved.step
        guard let way = ways[Place(process: step.process, position: step.position)] else {
            preconditionFailure("A process steps from a position that its control graph gave it.")
        }
        let fed = way + [step.result]
        let (position, readings) = try await reach(model, process: step.process, feeding: fed)
        remember(position, ofProcess: step.process, reachedBy: fed + readings.map(\.value))
        continuations[step] = Self.adding(position, after: readings[...], to: continuations[step])
    }

    private static func adding(
        _ position: ProcessPosition, after readings: ArraySlice<ProcessRun.Reading>, to known: Continuation?
    ) -> Continuation {
        guard let reading = readings.first else { return .position(position) }
        var branches: [ProcessValue: Continuation] = [:]
        if case .reading(_, let knownBranches) = known { branches = knownBranches }
        branches[reading.value] = adding(position, after: readings.dropFirst(), to: branches[reading.value])
        return .reading(reading.read, branches)
    }

    private mutating func remember(_ position: ProcessPosition, ofProcess process: Int, reachedBy way: [ProcessValue]) {
        let place = Place(process: process, position: position)
        if ways[place] == nil { ways[place] = way }
    }

    private mutating func reach<Model: DirectProcessModel>(
        _ model: Model, process: Int, feeding values: [ProcessValue]
    ) async throws -> (ProcessPosition, [ProcessRun.Reading]) {
        observedRuns += 1
        let run = ProcessRun(feeding: values, reading: model)
        do {
            try await ProcessRun.$current.withValue(run) { try await Model.run(model.processIDs[process]) }
            return (.finished, run.readings)
        } catch is ProcessRun.ReachedAwait {
            guard let arrival = run.arrival else { preconditionFailure("A run stopped at an await without recording it.") }
            let context: Int
            if let known = contextNumbers[arrival.context] {
                context = known
            } else {
                context = contexts.count
                contexts.append(arrival.context)
                contextNumbers[arrival.context] = context
            }
            return (.awaiting(turn: arrival.turn, line: arrival.line, column: arrival.column, context: context), run.readings)
        }
    }

    /// The position after `step` in `state`, or `nil` when the graph has not followed the step from such a state.
    @usableFromInline
    func position(after step: Step, in state: some Sendable) -> ProcessPosition? {
        guard var continuation = continuations[step] else { return nil }
        while true {
            switch continuation {
            case .position(let position):
                return position
            case .reading(let read, let branches):
                guard let branch = branches[read(state)] else { return nil }
                continuation = branch
            }
        }
    }
}

extension DirectProcessModel {
    /// One step of one process: runs the turn it awaits and, when the turn completes, moves the process to its
    /// next await. The process is the step's one parameter.
    @inlinable
    public mutating func processStep() throws -> String {
        guard let graph = ProcessControlGraph.current else {
            preconditionFailure("A process steps only while a check or a machine follows its control graph.")
        }
        let process = try oneOf(processIDs.indices)
        let position = control.waiting[process]
        guard case .awaiting(let turn, _, _, let context) = position else { throw Refused() }
        if case .completed(let result) = try self.turn(turn, with: graph.contexts[context].arguments) {
            let step = ProcessControlGraph.Step(process: process, position: position, result: result)
            guard let next = graph.position(after: step, in: self) else {
                throw ProcessControlGraph.Unobserved(step: step, state: self)
            }
            control.waiting[process] = next
        }
        return "\(Self.turns[turn])(\(processIDs[process]))"
    }
}

/// Checks every state that the initial states can reach by the model's actions and by the turns of its processes.
///
/// The search runs each turn as an action. When a turn completes with a result that no earlier step had at that
/// await, the search stops for one run of the process function, which gives the next await, and carries on.
public func check<Model: DirectProcessModel>(
    _ initial: [Model],
    comparison: DirectStateComparison = .exact,
    recordsTrace: Bool = true
) async throws -> DirectCheckReport<Model> {
    var graph = ProcessControlGraph()
    var started: [Model] = []
    for var model in initial {
        model.control.waiting = try await graph.starts(of: model)
        started.append(model)
    }
    let script = ChoiceScript()
    var search = DirectSearch(started, comparison: comparison, recordsTrace: recordsTrace, script: script)
    while true {
        let unobserved = ChoiceScript.$current.withValue(script) {
            ProcessControlGraph.$current.withValue(graph) { search.run() }
        }
        guard let unobserved else { return search.report }
        try await graph.observe(unobserved, of: Model.self)
    }
}
