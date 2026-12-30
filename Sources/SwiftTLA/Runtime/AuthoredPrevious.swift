extension CheckableModel where Self: Sendable {
    /// The model one move ago, for a check about moves:
    /// `@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }`.
    ///
    /// The compiler binds the source directly when checking a move. A direct read of
    /// the property has no source, even inside another model's check.
    public var previous: Self {
        preconditionFailure("`previous` is the model one move ago. It has a value only while the model checker "
            + "asks an @Invariant about a move.")
    }
}

/// The truth of a check about moves on the move from `state` to `nextState`. A step that leaves the state as it was
/// holds without calling the check, as `[][P]_vars` does in TLA+. `load` loads a state into the author's struct.
@_documentation(visibility: internal)
public func _authoredMove<Snapshot: Equatable, Model>(
    from state: Snapshot, to nextState: Snapshot, load: (Snapshot) throws -> Model, _ holds: (Model, Model) throws -> Bool
) throws -> Bool {
    guard state != nextState else { return true }
    let before = try load(state)
    let after = try load(nextState)
    return try holds(before, after)
}
