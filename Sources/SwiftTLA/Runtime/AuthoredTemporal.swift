// What a generated machine calls to check a `@Temporal` property with the author's own code.
//
// The compiler reads the property's shape once: which temporal words, in which nesting. The checker then calls the
// author's property in each state it asks about and takes the truth value of one leaf of the formula. A leaf that traps
// stops the program, and the process that runs the check reports it.

/// What `alwaysStep(on:)` does while the generated machine reads a temporal property of the author's struct.
///
/// A step leaf `[P(v, v')]_v` needs `v` in two states. The machine reads the property in the state before the step,
/// counting the step leaves; when there are some, it reads the property in the state after the step to record each
/// `v'`, and then reads it in the state before the step again, where each step leaf compares its `v` with its `v'`.
final class _AuthoredTemporalScope: Sendable {
    @TaskLocal static var current: _AuthoredTemporalScope?

    enum Mode: Sendable {
        /// The first reading: each step leaf counts itself and holds.
        case counting
        /// The reading in the state after the step: each step leaf records its value.
        case recording
        /// The last reading: each step leaf compares its value with the one recorded at its place.
        case comparing([any Sendable])
    }

    private struct Calls: Sendable {
        var position = 0
        var recorded: [any Sendable] = []
    }

    let mode: Mode
    private let calls = Locked(Calls())

    init(_ mode: Mode) { self.mode = mode }

    /// How many step leaves the reading met.
    var steps: Int { calls.withLock { $0.position } }

    /// The values the recording reading met, in order.
    var recorded: [any Sendable] { calls.withLock { $0.recorded } }

    /// The truth value of one step leaf in this reading.
    func step<Value: Equatable & Sendable>(_ value: Value, _ predicate: (Value, Value) -> Bool) -> Bool {
        let position = calls.withLock { calls in
            defer { calls.position += 1 }
            return calls.position
        }
        switch mode {
        case .counting:
            return true
        case .recording:
            calls.withLock { $0.recorded.append(value) }
            return true
        case .comparing(let recorded):
            guard recorded.indices.contains(position), let next = recorded[position] as? Value else {
                preconditionFailure("The temporal property met another step in the state after the step: "
                    + "write its temporal words so that they do not depend on the state.")
            }
            // A step that leaves the value as it was satisfies `[P]_v` without evaluating P, as TLA+ does.
            return value == next || predicate(value, next)
        }
    }
}

extension TemporalCondition where Expression == Bool {
    /// `[][P(v, v')]_v`: every step that changes `value` relates its value before and after. A step that leaves `value`
    /// as it was holds without calling `predicate`.
    public static func alwaysStep<Value: Equatable & Sendable>(
        on value: Value, _ predicate: (Value, Value) -> Bool
    ) -> Self {
        guard let scope = _AuthoredTemporalScope.current else {
            preconditionFailure("alwaysStep(on:) has a value only while the model checker reads the temporal property.")
        }
        return .always(scope.step(value, predicate))
    }
}

/// The author's temporal property in the state `state`, with each step leaf judged on the step to `nextState`.
/// `read` loads a state into the author's struct and returns the property.
@_documentation(visibility: internal)
public func _authoredTemporal<Snapshot>(
    in state: Snapshot, nextState: Snapshot, _ read: (Snapshot) throws -> TemporalCondition<Bool>
) throws -> TemporalCondition<Bool> {
    let counting = _AuthoredTemporalScope(.counting)
    let condition = try _AuthoredTemporalScope.$current.withValue(counting) { try read(state) }
    guard counting.steps > 0 else { return condition }
    let recording = _AuthoredTemporalScope(.recording)
    _ = try _AuthoredTemporalScope.$current.withValue(recording) { try read(nextState) }
    return try _AuthoredTemporalScope.$current.withValue(_AuthoredTemporalScope(.comparing(recording.recorded))) {
        try read(state)
    }
}

/// The checker's form of a temporal property whose shape the compiler read: leaf `i` of `shape` reads the author's
/// property with `read` and takes its leaf `i`. Leaves count in the order `TemporalCondition.predicates` lists them.
@_documentation(visibility: internal)
public func _authoredTemporalCondition<Snapshot>(
    _ shape: TemporalCondition<Bool>, _ read: @escaping @Sendable (Snapshot, Snapshot) throws -> TemporalCondition<Bool>
) -> TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool> {
    let form = shape.map { _ in false }
    var leaves = 0
    return form.map { _ -> @Sendable (Snapshot, Snapshot) throws -> Bool in
        let leaf = leaves
        leaves += 1
        return { state, nextState in
            let value = try read(state, nextState)
            guard value.map({ _ in false }) == form else {
                preconditionFailure("The temporal property took another shape in this state: "
                    + "write its temporal words so that they do not depend on the state.")
            }
            return value.predicates[leaf]
        }
    }
}
