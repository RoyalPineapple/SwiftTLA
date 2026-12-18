import Foundation

// How a generated machine learns, from the author's own compiled process function, which turn follows a turn.
//
// A process function only awaits the turns of its model and branches on what they return. The machine runs it from
// the top and gives each `await` its result at once, until one `await` has no result left: that turn is the position
// the results lead to. Nothing waits, so one plain call runs the function as far as that turn.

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

    private struct Progress: Sendable {
        var remaining: ArraySlice<any Sendable>
        var reached: Int?
    }
    private let progress: Locked<Progress>

    init(feeding results: [any Sendable]) { progress = Locked(Progress(remaining: results[...], reached: nil)) }

    var reached: Int? { progress.withLock { $0.reached } }

    /// The next result, or nil after recording that the run stops at `turn`.
    func result(ofTurn turn: Int) -> (any Sendable)? {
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

/// What the process function gets in place of a value that one turn returns for the next turn to take.
///
/// The function only passes such a value on, and for an optional tests whether it holds one: the compiler rejects every
/// other use. So the function never needs the value itself. The next turn's step reads it from the `@Control` field
/// where it waits, and the twin of that turn takes this token in its place.
@_documentation(visibility: internal)
public struct _Handed: Sendable {
    public init() {}
}

/// How the process function can branch on what one turn returns: the results the machine feeds it to try each way.
@_documentation(visibility: internal)
public enum _TurnResult: Sendable {
    /// Nothing, or a `Progress` with no completed value.
    case nothing
    /// A `Bool`, or a `Progress<Bool>`.
    case boolean
    /// A `Bool?` that a `while let` unwraps and tests at once.
    case optionalBoolean
    /// A value for the next turn, also a completed `Progress` value.
    case handed
    /// An optional value for the next turn, which a `while let` unwraps.
    case optionalHanded
}

/// The turn that follows each turn and result of one process function, learned by running the function.
@_documentation(visibility: internal)
public final class _AuthoredProcessControl: Sendable {
    /// The position after the function returned.
    public static let finished = -1

    /// One way out of a turn. A turn returns one kind of result, so `branch` tells its ways apart: nil for a turn that
    /// returns nothing or for a `Bool?` that is nil, otherwise the `Bool`, or for a handed value whether it holds one.
    private struct Key: Hashable, Sendable {
        let turn: Int
        let branch: Bool?
    }
    private struct Table: Sendable {
        /// Results that lead from the top of the function to each known turn.
        var paths: [Int: [any Sendable]] = [:]
        var next: [Key: Int] = [:]
    }
    private let table = Locked(Table())
    /// What each turn returns, by the number of its twin.
    private let turns: [_TurnResult]

    public init(turns: [_TurnResult] = []) { self.turns = turns }

    /// The turn after `turn` returned `result`.
    public func next(after turn: Int, result: Bool, running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        try next(Key(turn: turn, branch: result), feeding: result, running: function)
    }

    /// The turn after `turn` returned `result`, a `Bool?` that the function unwraps and tests at once.
    public func next(after turn: Int, result: Bool?, running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        try next(Key(turn: turn, branch: result), feeding: result, running: function)
    }

    /// The turn after `turn`, which returns nothing.
    public func next(after turn: Int, running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        try next(Key(turn: turn, branch: nil), feeding: (), running: function)
    }

    /// The turn after `turn` returned a value for the next turn. `holdsValue` is false only for an optional that is nil.
    /// The function branches on nothing else, so one row serves every value.
    public func next(after turn: Int, handing holdsValue: Bool, running function: @escaping @Sendable () async throws -> Void)
        throws -> Int {
        try next(Key(turn: turn, branch: holdsValue), feeding: Self.token(holdsValue), running: function)
    }

    /// What the twin of a turn that hands a value returns: `_Handed`, or `_Handed?` for an optional.
    private static func token(_ holdsValue: Bool) -> any Sendable {
        holdsValue ? _Handed() as any Sendable : _Handed?.none as any Sendable
    }

    private func next(_ key: Key, feeding result: any Sendable, running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        if let known = table.withLock({ $0.next[key] }) { return known }
        guard let path = try self.path(to: key.turn, running: function) else {
            preconditionFailure("The process function does not reach turn \(key.turn).")
        }
        let reached = try Self.reach(feeding: path + [result], running: function)
        table.withLock { table in
            table.next[key] = reached
            if table.paths[reached] == nil { table.paths[reached] = path + [result] }
        }
        return reached
    }

    /// Results that lead from the top of the function to `turn`.
    ///
    /// A state can stand at any turn, for example when a model starts from every state that satisfies an invariant.
    /// So the search starts at the first turn and tries each way the function can branch, nearest turns first.
    private func path(to turn: Int, running function: @escaping @Sendable () async throws -> Void) throws -> [any Sendable]? {
        if let known = table.withLock({ $0.paths[turn] }) { return known }
        let first = try Self.reach(feeding: [], running: function)
        table.withLock { $0.paths[first] = $0.paths[first] ?? [] }
        var queue: [(turn: Int, path: [any Sendable])] = [(first, [])]
        var seen: Set<Int> = [first]
        var index = 0
        while index < queue.count {
            let (at, path) = queue[index]
            index += 1
            if at == turn { return path }
            guard turns.indices.contains(at) else { continue }
            for (key, result) in Self.results(of: turns[at], turn: at) {
                let reached = try table.withLock({ $0.next[key] }) ?? Self.reach(feeding: path + [result], running: function)
                table.withLock { table in
                    table.next[key] = reached
                    if table.paths[reached] == nil { table.paths[reached] = path + [result] }
                }
                if seen.insert(reached).inserted { queue.append((reached, path + [result])) }
            }
        }
        return nil
    }

    /// Each result that `turn` can return, as the steps key and feed it: one for each way the function can branch.
    private static func results(of kind: _TurnResult, turn: Int) -> [(Key, any Sendable)] {
        switch kind {
        case .nothing:
            [(Key(turn: turn, branch: nil), () as any Sendable)]
        case .boolean:
            [true, false].map { (result: Bool) -> (Key, any Sendable) in (Key(turn: turn, branch: result), result) }
        case .optionalBoolean:
            [nil, true, false].map { (result: Bool?) -> (Key, any Sendable) in (Key(turn: turn, branch: result), result) }
        case .handed:
            [(Key(turn: turn, branch: true), token(true))]
        case .optionalHanded:
            [true, false].map { (holdsValue: Bool) -> (Key, any Sendable) in (Key(turn: turn, branch: holdsValue), token(holdsValue)) }
        }
    }

    private static func reach(feeding results: [any Sendable], running function: @escaping @Sendable () async throws -> Void) throws -> Int {
        guard #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) else {
            // shortcut: mark the generated Machine of a process model with this availability, then drop this guard.
            preconditionFailure("A model with a process needs macOS 15, iOS 18 or later.")
        }
        let run = _AuthoredProcessRun(feeding: results)
        let outcome = Locked<Result<Void, any Error>?>(nil)
        // The function runs on a thread of its own. A job that runs in place leaves the thread it ran on without a
        // current task, so the caller would lose its task-local values: the choices of the step that asked, and the
        // test that runs the check.
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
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
            done.signal()
        }
        thread.start()
        done.wait()
        switch outcome.withLock({ $0 }) {
        case .success: return finished
        case .failure(is _AuthoredProcessFrontier): return run.reached!
        case .failure(let error): throw error
        case nil: preconditionFailure("A process function awaited something other than a turn of its model.")
        }
    }
}

/// Whether a turn's `Progress` completed. The value it completed with waits in the state for the next turn.
/// Like `_authoredResult`, it gives the `try` in front of the author's call a throwing call.
@_documentation(visibility: internal)
public func _completed<Value: Sendable>(_ progress: Progress<Value>) throws -> Bool {
    if case .completed = progress { return true }
    return false
}

/// The value a turn takes from the turn before it: this process's entry of the `@Control` field that the earlier turn
/// returned. That turn read the entry itself, so it is missing only if a step in between removed its key.
@_documentation(visibility: internal)
public func _handedValue<Value>(_ stored: Value?) -> Value {
    guard let stored else { preconditionFailure("A turn's handed value is missing from its process's @Control entry.") }
    return stored
}
