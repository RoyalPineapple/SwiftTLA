/// Where a process waits.
public enum ProcessPosition: Hashable, Sendable {
    /// The process awaits the turn at `turn` of its model's `turns`, at this line and column of the source.
    case awaiting(turn: Int, line: Int, column: Int)
    /// The process function returned.
    case finished
}

/// The value a completed turn gives back to the process function that awaited it.
public struct TurnResult: Hashable, Sendable {
    private struct NoValue: Hashable, Sendable {}

    @usableFromInline let value: any Hashable & Sendable

    public init(_ value: some Hashable & Sendable) { self.value = value }

    /// The result of a turn that returns nothing.
    public static let none = TurnResult(NoValue())

    public static func == (first: TurnResult, second: TurnResult) -> Bool { AnyHashable(first.value) == AnyHashable(second.value) }

    public func hash(into hasher: inout Hasher) { hasher.combine(AnyHashable(value)) }
}

/// What one run of a turn's method did.
public enum TurnOutcome: Equatable, Sendable {
    /// The turn did not finish. Its writes land and the process awaits the same turn again.
    case pending
    /// The turn finished with this result. The process moves to its next await.
    case completed(TurnResult)
}

/// One turn of a model's processes.
public struct DirectTurn: Equatable, Sendable {
    public let name: String
    /// Every result the turn can complete with.
    public let results: [TurnResult]

    public init(_ name: String, results: [TurnResult] = [.none]) {
        self.name = name
        self.results = results
    }

    /// A turn that completes with true or false.
    public static func deciding(_ name: String) -> DirectTurn { DirectTurn(name, results: [TurnResult(true), TurnResult(false)]) }
}

/// The position of every process of a model. It is part of the model's state.
public struct ProcessControl: Hashable, Sendable {
    /// One position for each element of the model's `processIDs`, in that order. Empty until a check or a machine
    /// starts the processes.
    public var positions: [ProcessPosition] { waiting }

    @usableFromInline var waiting: [ProcessPosition] = []

    public init() {}

    /// The index in `turns` of the turn that the process at `process` awaits, or `nil` when it has finished.
    public func awaitedTurn(ofProcessAt process: Int) -> Int? {
        guard case .awaiting(let turn, _, _) = positions[process] else { return nil }
        return turn
    }
}
