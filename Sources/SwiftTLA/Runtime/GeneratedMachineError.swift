/// Reports a generated-machine execution failure.
public enum GeneratedMachineError: Error, Equatable, Sendable {
    case noInitialState
    case ambiguousInitialState
    case invalidInitialState
    case noMatchingSuccessor
    case ambiguousAction
}

public enum GeneratedMachineStateDiagnostic: Error, Sendable, Equatable {
    case typeMismatch(path: String, expected: String, actual: String)
}

/// A failure of a pair of machines while it delivers the messages between its two models.
public enum PairedMachineError: Error, Equatable, Sendable {
    /// A message waits and no delivery can run: the receiver cannot accept the front message of a wire
    /// that does not discard, or a delivery waits for room in the other queue.
    case undeliveredMessage
    /// Each delivery causes another message and the same state comes back, so the queues never become empty.
    case deliveriesDoNotSettle
}
