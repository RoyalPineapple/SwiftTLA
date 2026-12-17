import Foundation

// How a generated machine learns, from the author's own compiled process function, which turn follows a turn.
//
// A process function only awaits the turns of its model and branches on what they return. The machine runs it from
// the top and gives each `await` its result at once, until one `await` has no result left: that turn is the position
// the results lead to. Nothing waits, so one plain call runs the function as far as that turn.

/// A value behind a lock. The values here hold `Any`, which `Locked` in SwiftTLADirect does not take.
private final class Guarded<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withLock<Output>(_ body: (inout Value) throws -> Output) rethrows -> Output {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}

/// Runs each job where it is enqueued. A function whose every `await` answers at once then ends inside the call that starts it.
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
private final class InPlaceExecutor: TaskExecutor {
    func enqueue(_ job: consuming ExecutorJob) {
        job.runSynchronously(on: asUnownedTaskExecutor())
    }
}

/// One run of a process function: the results still to hand out, then the turn the run stopped at.
@_documentation(visibility: internal)
public final class _AuthoredProcessRun: Sendable {
    @TaskLocal static var current: _AuthoredProcessRun?

    private struct Progress {
        var remaining: ArraySlice<Any>
        var reached: Int?
    }
    private let progress: Guarded<Progress>

    init(feeding results: [Any]) { progress = Guarded(Progress(remaining: results[...], reached: nil)) }

    var reached: Int? { progress.withLock { $0.reached } }

    /// The next result, or nil after recording that the run stops at `turn`.
    func result(ofTurn turn: Int) -> Any? {
        progress.withLock { progress in
            if let result = progress.remaining.popFirst() { return result }
            progress.reached = turn
            return nil
        }
    }
}

/// Ends a run of a process function at the first turn that has no result yet.
@_documentation(visibility: internal)
public struct _AuthoredProcessFrontier: Error {}

/// What the macro's twin of turn number `turn` awaits: the result the machine holds for it, or the end of this run.
@_documentation(visibility: internal)
public func _awaitedTurn<Result>(_ turn: Int, returning _: Result.Type = Result.self) async throws -> Result {
    guard let run = _AuthoredProcessRun.current else {
        preconditionFailure("A process function runs only inside its machine. Send the turns to the machine.")
    }
    guard let result = run.result(ofTurn: turn) else { throw _AuthoredProcessFrontier() }
    return result as! Result // swiftlint:disable:this force_cast
}

/// The turn that follows each turn and result of one process function, learned by running the function.
@_documentation(visibility: internal)
public final class _AuthoredProcessControl: Sendable {
    /// The position after the function returned.
    public static let finished = -1

    private struct Key: Hashable {
        let turn: Int
        let result: AnyHashable
    }
    private struct Table {
        /// Results that lead from the top of the function to each known turn.
        var paths: [Int: [Any]] = [:]
        var next: [Key: Int] = [:]
    }
    private let table = Guarded(Table())

    public init() {}

    /// The turn after `turn` returned `result`.
    public func next<Result: Hashable>(
        after turn: Int, result: Result, running function: @escaping @Sendable () async throws -> Void
    ) throws -> Int {
        try next(Key(turn: turn, result: AnyHashable(result)), feeding: result, running: function)
    }

    /// The turn after `turn`, which returns nothing.
    public func next(after turn: Int, running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        try next(Key(turn: turn, result: AnyHashable(0)), feeding: (), running: function)
    }

    private func next(_ key: Key, feeding result: Any, running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        if let known = table.withLock({ $0.next[key] }) { return known }
        var path = table.withLock { $0.paths[key.turn] }
        if path == nil {
            // The search reaches a turn only from the first turn or from a turn it already asked about.
            let first = try Self.reach(feeding: [], running: function)
            table.withLock { $0.paths[first] = $0.paths[first] ?? [] }
            path = table.withLock { $0.paths[key.turn] }
        }
        guard let path else { preconditionFailure("The process function does not reach turn \(key.turn).") }
        let reached = try Self.reach(feeding: path + [result], running: function)
        table.withLock { table in
            table.next[key] = reached
            if table.paths[reached] == nil { table.paths[reached] = path + [result] }
        }
        return reached
    }

    private static func reach(feeding results: [Any], running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) else {
            // shortcut: mark the generated Machine of a process model with this availability, then drop this guard.
            preconditionFailure("A model with a process needs macOS 15, iOS 18 or later.")
        }
        let run = _AuthoredProcessRun(feeding: results)
        let outcome = Guarded<Result<Void, any Error>?>(nil)
        _ = _AuthoredProcessRun.$current.withValue(run) {
            Task(executorPreference: InPlaceExecutor()) {
                do {
                    try await function()
                    outcome.withLock { $0 = .success(()) }
                } catch {
                    outcome.withLock { $0 = .failure(error) }
                }
            }
        }
        switch outcome.withLock({ $0 }) {
        case .success: return finished
        case .failure(is _AuthoredProcessFrontier): return run.reached!
        case .failure(let error): throw error
        case nil: preconditionFailure("A process function awaited something other than a turn of its model.")
        }
    }
}
