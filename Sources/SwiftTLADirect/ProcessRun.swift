/// One run of a process function, from its start to the first await it has no result for.
///
/// The run is fed what the process took from the library on its way to where it waits: the result of each turn
/// it completed and each value it read from the state for a procedure call. The function takes them in order and
/// carries on, so it arrives where the process waits without running any turn again. Past the fed values it reads
/// the state it is given, and it stops at the next await.
public final class ProcessRun: Sendable {
    /// The run reached an await that it has no result for.
    struct ReachedAwait: Error {}

    /// The await a run stopped at.
    struct Arrival: Sendable {
        let turn: Int
        let line: Int
        let column: Int
        let context: ProcessContext
    }

    /// A value the run read from the state, and how to read it from another state.
    struct Reading: Sendable {
        let read: @Sendable (any Sendable) -> ProcessValue
        let value: ProcessValue
    }

    private struct Progress: Sendable {
        var remaining: ArraySlice<ProcessValue>
        var calls: [ProcedureCall] = []
        var readings: [Reading] = []
        var arrival: Arrival?
    }

    private let progress: Locked<Progress>
    private let state: any Sendable

    /// The run of the process function that the current task is inside.
    @TaskLocal static var current: ProcessRun?

    init(feeding values: [ProcessValue], reading state: any Sendable) {
        progress = Locked(Progress(remaining: values[...]))
        self.state = state
    }

    var arrival: Arrival? { progress.withLock { $0.arrival } }

    /// What the run read from its state after the fed values ended.
    var readings: [Reading] { progress.withLock { $0.readings } }

    private static var running: ProcessRun {
        guard let run = current else {
            preconditionFailure("A process function runs only inside a check or a machine.")
        }
        return run
    }

    private func next(turn: Int, arguments: ProcessValue, line: Int, column: Int) throws -> ProcessValue {
        try progress.withLock {
            if let result = $0.remaining.popFirst() { return result }
            let context = ProcessContext(calls: $0.calls, arguments: arguments)
            $0.arrival = Arrival(turn: turn, line: line, column: column, context: context)
            throw ReachedAwait()
        }
    }

    /// The result of the awaited turn. The async method that the model macro writes for each turn calls this with
    /// the arguments the process function gave the turn.
    public static func result<Value: Hashable & Sendable>(
        ofTurn turn: Int, arguments: ProcessValue = .none, line: Int, column: Int, as type: Value.Type = Value.self
    ) async throws -> Value {
        try running.next(turn: turn, arguments: arguments, line: line, column: column).unwrapped()
    }

    /// Waits for a turn that returns nothing.
    public static func completion(ofTurn turn: Int, arguments: ProcessValue = .none, line: Int, column: Int) async throws {
        _ = try running.next(turn: turn, arguments: arguments, line: line, column: column)
    }

    /// Runs the body of a procedure as a call from this line and column. The awaits inside it belong to the call,
    /// so the same procedure called from two places returns to the right one.
    public static func call(
        _ procedure: String, arguments: ProcessValue = .none, line: Int, column: Int, _ body: () async throws -> Void
    ) async throws {
        let run = running
        let call = ProcedureCall(procedure: procedure, line: line, column: column, arguments: arguments)
        run.progress.withLock { $0.calls.append(call) }
        try await body()
        run.progress.withLock { _ = $0.calls.removeLast() }
    }

    /// The value at `keyPath` of the model's state as it is when the process function asks: after the writes of the
    /// turn it has just completed. A procedure call takes an argument from the state through this.
    public static func read<Model: Sendable, Value: Hashable & Sendable>(
        _ keyPath: any KeyPath<Model, Value> & Sendable
    ) -> Value {
        let run = running
        return run.progress.withLock {
            if let fed = $0.remaining.popFirst() { return fed.unwrapped() }
            let read: @Sendable (any Sendable) -> ProcessValue = { state in
                guard let model = state as? Model else { preconditionFailure("A process reads the state of its own model.") }
                return ProcessValue(model[keyPath: keyPath])
            }
            let value = read(run.state)
            $0.readings.append(Reading(read: read, value: value))
            return value.unwrapped()
        }
    }
}

/// What an await is inside of and what it passes: the procedure calls that have not returned, outermost first, and
/// the arguments of the awaited turn.
public struct ProcessContext: Hashable, Sendable {
    public let calls: [ProcedureCall]
    public let arguments: ProcessValue
}
