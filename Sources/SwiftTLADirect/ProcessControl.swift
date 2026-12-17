/// A value that a process function hands to the library or takes from it: the result of a turn, the arguments of
/// an awaited turn, or the arguments of a procedure call.
public struct ProcessValue: Hashable, Sendable, CustomStringConvertible {
    private struct NoValue: Hashable, Sendable {}

    @usableFromInline let value: any Hashable & Sendable

    public init(_ value: some Hashable & Sendable) { self.value = value }

    /// The value of a turn that returns nothing or of a call that passes nothing.
    public static let none = ProcessValue(NoValue())

    /// The wrapped value. It is a programming error to ask for another type than the one wrapped.
    public func unwrapped<Value>(as type: Value.Type = Value.self) -> Value {
        guard let value = value as? Value else { preconditionFailure("\(self.value) is not a \(Value.self).") }
        return value
    }

    public static func == (first: ProcessValue, second: ProcessValue) -> Bool { AnyHashable(first.value) == AnyHashable(second.value) }

    public func hash(into hasher: inout Hasher) { hasher.combine(AnyHashable(value)) }

    public var description: String { value is NoValue ? "()" : String(describing: value) }
}

/// One call of a procedure that has not returned: the procedure, the place that called it and its arguments.
public struct ProcedureCall: Hashable, Sendable {
    public let procedure: String
    public let line: Int
    public let column: Int
    public let arguments: ProcessValue
}

/// Where a process waits.
public enum ProcessPosition: Hashable, Sendable {
    /// The process awaits the turn at `turn` of its model's `turns`, at this line and column of the source.
    /// `context` names the procedure calls around the await and the arguments of the turn. A check or a machine
    /// gives the number, and it means the same for as long as that check or machine runs.
    case awaiting(turn: Int, line: Int, column: Int, context: Int)
    /// The process function returned.
    case finished
}

/// What one run of a turn's method did.
public enum TurnOutcome: Equatable, Sendable {
    /// The turn did not finish. Its writes land and the process awaits the same turn again.
    case pending
    /// The turn finished with this result. The process moves to its next await.
    case completed(ProcessValue)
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
        guard case .awaiting(let turn, _, _, _) = positions[process] else { return nil }
        return turn
    }
}
