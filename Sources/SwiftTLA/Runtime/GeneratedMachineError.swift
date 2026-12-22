/// Reports a generated-machine execution failure.
public enum GeneratedMachineError: Error, Equatable, Sendable {
    case noInitialState
    case ambiguousInitialState
    case invalidInitialState
    /// The machine cannot take the action now. `reason` is the author's text from the `#when` that said no,
    /// `try #when(ready, "Sandwich isn’t ready")`, or `nil` when no `#when` with a reason refused it.
    case noMatchingSuccessor(reason: String? = nil)
    case ambiguousAction
}

extension GeneratedMachineError: CustomStringConvertible {
    /// The case name, then what it means for the call that threw it.
    public var description: String {
        switch self {
        case .noInitialState: "noInitialState: the model has no initial state."
        case .ambiguousInitialState: "ambiguousInitialState: the model has several initial states. Pass the one to start from."
        case .invalidInitialState: "invalidInitialState: the given state is not an initial state of the model."
        case .noMatchingSuccessor(let reason?): "noMatchingSuccessor: \(reason)"
        case .noMatchingSuccessor(nil):
            "noMatchingSuccessor: the machine cannot take this action now. A #when does not hold, an argument is outside "
                + "its values, or a queue that the action writes to is full."
        case .ambiguousAction: "ambiguousAction: the action has several outcomes in this state."
        }
    }
}

public enum GeneratedMachineStateDiagnostic: Error, Sendable, Equatable {
    case typeMismatch(path: String, expected: String, actual: String)
}
