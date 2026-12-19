// Support for the types of authored process turns. The compiler resolves each continuation once,
// and the generated machine runs the author's synchronous step then takes that continuation.

/// Stops a direct call of the type-checking overload of an authored process turn.
@_documentation(visibility: internal)
public func _unavailableProcessCall() -> Never {
    preconditionFailure("Execute the process through its generated Machine.")
}

/// What the process function gets in place of a value that one turn returns for the next turn to take.
///
/// The function only passes such a value on, and for an optional tests whether it holds one: the compiler rejects every
/// other use. So the function never needs the value itself. The next turn's step reads it from the state field
/// where it waits, and the twin of that turn takes this token in its place.
@_documentation(visibility: internal)
public struct _Handed: Sendable {
    public init() {}
}

/// Whether a turn's `Progress` completed. The value it completed with waits in the state for the next turn.
/// Like `_authoredResult`, it gives the `try` in front of the author's call a throwing call.
@_documentation(visibility: internal)
public func _completed<Value: Sendable>(_ progress: Progress<Value>) throws -> Bool {
    if case .completed = progress { return true }
    return false
}

/// The value a turn takes from the turn before it: this process's entry of the state field that the earlier turn
/// returned. That turn read the entry itself, so it is missing only if a step in between removed its key.
@_documentation(visibility: internal)
public func _handedValue<Value>(_ stored: Value?) -> Value {
    guard let stored else { preconditionFailure("A turn's handed value is missing from its process's entry of the state field.") }
    return stored
}
