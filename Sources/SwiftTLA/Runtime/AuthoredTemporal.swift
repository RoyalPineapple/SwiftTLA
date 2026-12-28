/// The scope of one predicate in the gate's checked temporal declaration.
@_documentation(visibility: internal)
public enum _TemporalScope: Sendable {
    case state
    case move
    /// An externally supplied predicate can inspect both arguments on either query.
    case predicate
}

/// One column of a bound declaration. A getter returns its columns in authored
/// order. Copies and physical occurrences select their own rows independently.
@_documentation(visibility: internal)
public struct _TemporalPredicate<Snapshot: Sendable>: Sendable {
    let scope: _TemporalScope
    let column: Int
    fileprivate let binding: TemporalDeclaration?
    let read: @Sendable (Snapshot, Snapshot) throws -> [Bool]

    public init(_ predicate: @escaping @Sendable (Snapshot, Snapshot) throws -> Bool) {
        self.init(scope: .predicate, column: 0, binding: nil) { [try predicate($0, $1)] }
    }

    private init(scope: _TemporalScope, column: Int, binding: TemporalDeclaration?,
                 read: @escaping @Sendable (Snapshot, Snapshot) throws -> [Bool]) {
        self.scope = scope
        self.column = column
        self.binding = binding
        self.read = read
    }

    public static func bind(
        _ shape: TemporalCondition<_TemporalScope>,
        _ getter: @escaping @Sendable (Snapshot, Snapshot) throws -> TemporalProperty
    ) -> TemporalCondition<Self> {
        let declaration = shape.predicates.count > 1 ? TemporalDeclaration() : nil
        var index = 0
        return shape.map { scope in
            defer { index += 1 }
            return Self(scope: scope, column: index, binding: declaration) { start, end in
                try getter(start, end).predicates
            }
        }
    }

    func project<Root: Sendable>(_ values: @escaping @Sendable (Root, Root) throws -> (Snapshot, Snapshot)) -> _TemporalPredicate<Root> {
        _TemporalPredicate<Root>(scope: scope, column: column, binding: binding) { start, end in
            let pair = try values(start, end)
            return try read(pair.0, pair.1)
        }
    }

    public func callAsFunction(_ before: Snapshot, _ after: Snapshot) throws -> Bool {
        try read(before, after)[column]
    }
}

private final class TemporalDeclaration: Sendable {}

/// A row is an actual arrival or move ordinal, never a state hash.
/// A one-predicate getter needs no sibling evidence.
struct TemporalReadings: Sendable {
    private var values: [Int: [ObjectIdentifier: [Bool]]] = [:]

    var isEmpty: Bool { values.isEmpty }

    mutating func answer<State: Sendable>(_ predicate: _TemporalPredicate<State>, at row: Int,
                                          _ before: State, _ after: State) throws -> Bool {
        guard let declaration = predicate.binding else { return try predicate(before, after) }
        let key = ObjectIdentifier(declaration)
        if let columns = values[row]?[key] { return columns[predicate.column] }
        let columns = try predicate.read(before, after)
        values[row, default: [:]][key] = columns
        return columns[predicate.column]
    }

    /// The finite collector names a state with a positive number and a move
    /// with a negative slot. The judge asks for the very same physical rows.
    mutating func admit(_ arrival: Self, state: Int, move: Int?) {
        if let row = arrival.values[0], values[state] == nil { values[state] = row }
        if let move, let row = arrival.values[1] { values[-move] = row }
    }
}

extension TemporalCondition {
    package func bound<Value: Sendable>() -> TemporalCondition<_TemporalPredicate<Value>>
        where Expression == @Sendable (Value, Value) throws -> Bool {
        map { _TemporalPredicate($0) }
    }

    @_documentation(visibility: internal)
    public func _predicates<Value: Sendable>() -> TemporalCondition<@Sendable (Value, Value) throws -> Bool>
        where Expression == _TemporalPredicate<Value> {
        map { predicate in { @Sendable first, second in try predicate(first, second) } }
    }
}

/// A step's selected successor values, lent to the authored getter just as
/// 'previous' lends the source to a move invariant. A state read stutters.
private final class SelectedValues: Sendable {
    @TaskLocal static var current: SelectedValues?
    private let remaining: Locked<ArraySlice<any Sendable>>

    init(_ values: [any Sendable]) { remaining = Locked(values[...]) }

    func next<Value>(as _: Value.Type) -> Value {
        let item = remaining.withLock { $0.popFirst() }
        guard let item, let value = item as? Value else {
            preconditionFailure("An alwaysStep selection must match the checked argument at its declaration site.")
        }
        return value
    }
}

extension TemporalCondition where Expression == Bool {
    /// Each step that changes the selected value must relate the two values.
    public static func alwaysStep<Value: Equatable & Sendable>(
        on value: Value, _ predicate: (Value, Value) -> Bool
    ) -> Self {
        guard let selection = SelectedValues.current else { return .always(true) }
        let next = selection.next(as: Value.self)
        return .always(value == next || predicate(value, next))
    }
}

/// Only a move needs projections of the successor. The authored formula is
/// entered once on the current value, including any Swift short-circuiting.
@_documentation(visibility: internal)
public func _withTemporalSelections(
    _ values: [any Sendable], _ read: () throws -> TemporalProperty
) rethrows -> TemporalProperty {
    try SelectedValues.$current.withValue(SelectedValues(values), operation: read)
}

// BOOTSTRAP ONLY — remove with regenerated engine models.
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
