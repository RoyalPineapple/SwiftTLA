/// One run of a process function, from its start to the first await it has no result for.
///
/// The run is fed the results of the turns the process has completed. Each awaited turn takes the next result and
/// the function carries on, so it arrives where the process waits without running any turn again.
public final class ProcessRun: Sendable {
    /// The run reached an await that it has no result for.
    @usableFromInline
    struct ReachedAwait: Error {}

    private struct Progress: Sendable {
        var remaining: ArraySlice<TurnResult>
        var reached: ProcessPosition?
    }

    private let progress: Locked<Progress>

    /// The run of the process function that the current task is inside.
    @TaskLocal static var current: ProcessRun?

    init(feeding results: [TurnResult]) {
        progress = Locked(Progress(remaining: results[...]))
    }

    var reached: ProcessPosition? { progress.withLock { $0.reached } }

    private func next(turn: Int, line: Int, column: Int) throws -> TurnResult {
        try progress.withLock {
            if let result = $0.remaining.popFirst() { return result }
            $0.reached = .awaiting(turn: turn, line: line, column: column)
            throw ReachedAwait()
        }
    }

    /// The result of the awaited turn. The async method that the model macro writes for each turn calls this.
    public static func result<Value: Hashable & Sendable>(
        ofTurn turn: Int, line: Int, column: Int, as type: Value.Type = Value.self
    ) async throws -> Value {
        guard let run = current else {
            preconditionFailure("A turn is only awaited while a check or a machine runs its process.")
        }
        let result = try run.next(turn: turn, line: line, column: column)
        guard let value = result.value as? Value else {
            preconditionFailure("Turn \(turn) completed with \(result.value), which is not a \(Value.self).")
        }
        return value
    }

    /// Waits for a turn that returns nothing.
    public static func completion(ofTurn turn: Int, line: Int, column: Int) async throws {
        guard let run = current else {
            preconditionFailure("A turn is only awaited while a check or a machine runs its process.")
        }
        _ = try run.next(turn: turn, line: line, column: column)
    }
}
