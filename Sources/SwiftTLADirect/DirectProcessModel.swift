/// A model whose processes are its own async functions.
///
/// A process function awaits one turn after another. Each turn is a synchronous method of the model, and a check
/// runs it like an action: on a copy of the state, kept when it returns. The function itself only orders the turns.
/// It is static, so it cannot read or write the state. It must also keep nothing in a local variable from one await
/// to the next. A process is then fully described by the await it waits at.
public protocol DirectProcessModel: DirectModel {
    associatedtype ProcessID: Hashable & Sendable

    /// The turns that the process functions await.
    static var turns: [DirectTurn] { get }

    /// The processes of this model.
    var processIDs: [ProcessID] { get }

    /// Where each process waits.
    var control: ProcessControl { get set }

    /// Calls the authored process function for `process`.
    static func run(_ process: ProcessID) async throws

    /// Calls the authored method of the turn at `index` of `turns` for `process`.
    mutating func turn(_ index: Int, of process: ProcessID) throws -> TurnOutcome
}

/// Why a process function cannot be checked.
public enum ProcessControlError: Error, Equatable, Sendable {
    /// After the await of `turn` at this line and column, the function carried on differently in two runs that
    /// gave that turn the same result. It keeps a value from an earlier turn. Keep that value in the model's state.
    case dependsOnEarlierTurns(turn: String, line: Int, column: Int)
}

/// The order of each process's turns, observed by running the model's own process functions.
public struct ProcessControlGraph: Sendable {
    @usableFromInline
    struct Step: Hashable, Sendable {
        let process: Int
        let position: ProcessPosition
        let result: TurnResult

        @usableFromInline
        init(process: Int, position: ProcessPosition, result: TurnResult) {
            self.process = process
            self.position = position
            self.result = result
        }
    }

    /// The first await of each process.
    public private(set) var starts: [ProcessPosition] = []
    @usableFromInline var successors: [Step: ProcessPosition] = [:]
    /// How many times a process function ran to find this graph.
    public private(set) var observedRuns = 0

    /// The graph that the current task's check or machine follows.
    @TaskLocal @usableFromInline static var current: ProcessControlGraph?

    /// Runs each process function of `model` with every result that each of its turns can complete with.
    ///
    /// When two different runs arrive at one await, the function must carry on from it in the same way after both.
    /// A function that does not has kept something from an earlier turn in a local variable, and the await alone
    /// does not describe its process: `ProcessControlError.dependsOnEarlierTurns` is thrown.
    public init<Model: DirectProcessModel>(observing model: Model) async throws {
        for process in model.processIDs.indices {
            let start = try await reach(model, process: process, feeding: [])
            starts.append(start)
            var histories = [start: [TurnResult]()]
            var pending = [start]
            var arrivals: [(position: ProcessPosition, history: [TurnResult])] = []
            while let position = pending.popLast() {
                guard case .awaiting(let turn, _, _) = position, let history = histories[position] else { continue }
                for result in Model.turns[turn].results {
                    let next = try await reach(model, process: process, feeding: history + [result])
                    successors[Step(process: process, position: position, result: result)] = next
                    if histories[next] == nil {
                        histories[next] = history + [result]
                        pending.append(next)
                    } else {
                        arrivals.append((next, history + [result]))
                    }
                }
            }
            for arrival in arrivals {
                guard case .awaiting(let turn, let line, let column) = arrival.position else { continue }
                for result in Model.turns[turn].results {
                    let next = try await reach(model, process: process, feeding: arrival.history + [result])
                    guard next == successors[Step(process: process, position: arrival.position, result: result)] else {
                        throw ProcessControlError.dependsOnEarlierTurns(turn: Model.turns[turn].name, line: line, column: column)
                    }
                }
            }
        }
    }

    private mutating func reach<Model: DirectProcessModel>(
        _ model: Model, process: Int, feeding results: [TurnResult]
    ) async throws -> ProcessPosition {
        observedRuns += 1
        let run = ProcessRun(feeding: results)
        do {
            try await ProcessRun.$current.withValue(run) { try await Model.run(model.processIDs[process]) }
            return .finished
        } catch is ProcessRun.ReachedAwait {
            guard let reached = run.reached else { preconditionFailure("A run stopped at an await without recording it.") }
            return reached
        }
    }

    @usableFromInline
    func position(after step: Step) -> ProcessPosition {
        guard let next = successors[step] else {
            preconditionFailure("A turn completed with \(step.result.value), which its DirectTurn does not list.")
        }
        return next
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
        guard case .awaiting(let turn, _, _) = position else { throw Refused() }
        let id = processIDs[process]
        if case .completed(let result) = try self.turn(turn, of: id) {
            control.waiting[process] = graph.position(after: .init(process: process, position: position, result: result))
        }
        return "\(Self.turns[turn].name)(\(id))"
    }
}

/// Checks every state that the initial states can reach by the model's actions and by the turns of its processes.
///
/// It first runs the process functions to observe the order of their turns, then searches as for any model.
public func check<Model: DirectProcessModel>(
    _ initial: [Model],
    comparison: DirectStateComparison = .exact,
    recordsTrace: Bool = true
) async throws -> DirectCheckReport<Model> {
    guard let first = initial.first else { preconditionFailure("A check needs an initial state.") }
    let graph = try await ProcessControlGraph(observing: first)
    let started = initial.map { model in
        var model = model
        model.control.waiting = graph.starts
        return model
    }
    return ProcessControlGraph.$current.withValue(graph) {
        check(started, comparison: comparison, recordsTrace: recordsTrace)
    }
}
