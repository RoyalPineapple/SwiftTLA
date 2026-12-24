/// Reports a generated-machine execution failure.
public enum GeneratedMachineError: Error, Equatable, Sendable {
    case noInitialState
    case ambiguousInitialState
    case invalidInitialState
    /// The machine cannot take the action now, and `reason` says why: the author's text from the `#when` that said
    /// no, `try #when(ready, "Sandwich isn’t ready")`, the condition itself for a `#when` written without one
    /// (`count < 2 does not hold`), or what else stopped the step, such as a full wire. When the runs of a `#oneOf`
    /// were refused for different reasons, each distinct reason appears once, sorted and joined by `; `.
    case noMatchingSuccessor(reason: String)
    case ambiguousAction
}

extension GeneratedMachineError: CustomStringConvertible {
    /// The case name, then what it means for the call that threw it.
    public var description: String {
        switch self {
        case .noInitialState: "noInitialState: the model has no initial state."
        case .ambiguousInitialState: "ambiguousInitialState: the model has several initial states. Pass the one to start from."
        case .invalidInitialState: "invalidInitialState: the given state is not an initial state of the model."
        case .noMatchingSuccessor(let reason): "noMatchingSuccessor: \(reason)"
        case .ambiguousAction: "ambiguousAction: the action has several outcomes in this state."
        }
    }
}

public enum GeneratedMachineStateDiagnostic: Error, Sendable, Equatable {
    case typeMismatch(path: String, expected: String, actual: String)
}
