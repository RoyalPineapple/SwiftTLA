// What a check that reads `previous` runs on.
//
// `@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }` is a claim about every move. The
// checker holds both states of a move. It loads the state after the move into the author's struct and calls the
// property there, with the state before the move lent through a task-local for exactly that call. Nothing in a running
// machine sets it, so the shipped machine neither keeps nor copies a previous state.

enum _AuthoredPrevious {
    @TaskLocal static var model: (any Sendable)?
}

extension CheckableModel where Self: Sendable {
    /// The model one move ago, for a check about moves:
    /// `@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }`.
    ///
    /// The checker asks such a check after every move that changes the state, so the start, which no move reached, is
    /// not asked. `previous` has a value only while the checker asks the check; the model reader refuses it anywhere
    /// else in a model, and reading it from application code stops the program.
    public var previous: Self {
        guard let before = _AuthoredPrevious.model as? Self else {
            preconditionFailure("`previous` is the model one move ago. It has a value only while the model checker "
                + "asks an @Invariant about a move.")
        }
        return before
    }
}

/// The truth of a check about moves on the move from `state` to `nextState`. A step that leaves the state as it was
/// holds without calling the check, as `[][P]_vars` does in TLA+. `load` loads a state into the author's struct.
@_documentation(visibility: internal)
public func _authoredMove<Snapshot: Equatable, Model: Sendable>(
    from state: Snapshot, to nextState: Snapshot, load: (Snapshot) throws -> Model, _ holds: (Model) throws -> Bool
) throws -> Bool {
    guard state != nextState else { return true }
    let before = try load(state)
    let after = try load(nextState)
    return try _AuthoredPrevious.$model.withValue(before) { try holds(after) }
}
