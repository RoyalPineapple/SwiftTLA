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
    let observesIdle: Bool
    let column: Int
    fileprivate let binding: TemporalDeclaration?
    let read: @Sendable (Snapshot, Snapshot) throws -> [Bool]

    public init(_ predicate: @escaping @Sendable (Snapshot, Snapshot) throws -> Bool) {
        self.init(scope: .predicate, column: 0, binding: nil) { [try predicate($0, $1)] }
    }

    private init(scope: _TemporalScope, column: Int, binding: TemporalDeclaration?, observesIdle: Bool = false,
                 read: @escaping @Sendable (Snapshot, Snapshot) throws -> [Bool]) {
        self.scope = scope
        self.observesIdle = observesIdle
        self.column = column
        self.binding = binding
        self.read = read
    }

    public static func bind(
        _ shape: TemporalCondition<_TemporalScope>, observesIdle: Bool = false,
        _ getter: @escaping @Sendable (Snapshot, Snapshot) throws -> TemporalProperty
    ) -> TemporalCondition<Self> {
        let declaration = shape.predicates.count > 1 ? TemporalDeclaration() : nil
        var index = 0
        return shape.map { scope in
            defer { index += 1 }
            return Self(scope: scope, column: index, binding: declaration, observesIdle: observesIdle) { start, end in
                try getter(start, end).predicates
            }
        }
    }

    func project<Root: Sendable>(
        collecting owner: (@Sendable (Root, Root) -> _AuthoredEnabledness.Binding?)? = nil,
        _ values: @escaping @Sendable (Root, Root) throws -> (Snapshot, Snapshot)
    ) -> _TemporalPredicate<Root> {
        _TemporalPredicate<Root>(scope: scope, column: column, binding: binding) { start, end in
            func answer() throws -> [Bool] {
                let pair = try values(start, end)
                return try read(pair.0, pair.1)
            }
            guard let binding = owner?(start, end) else { return try answer() }
            return try _AuthoredEnabledness.$current.withValue(binding, operation: answer)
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
