// Support for the types of authored process turns. The compiler resolves each continuation once,
// and the generated machine runs the author's synchronous step then takes that continuation.

/// Stops a direct call of the type-checking overload of an authored process turn.
@_documentation(visibility: internal)
public func _unavailableProcessCall() -> Never {
    preconditionFailure("Execute the process through its generated Machine.")
}

/// A successor is visited only after its step returned. The outer optional
/// records that return even when the step's payload is itself nil.
@_documentation(visibility: internal)
public func _handedValue<Value>(_ stored: Value?) -> Value {
    guard let stored else { preconditionFailure("A process successor was visited before its step returned.") }
    return stored
}
