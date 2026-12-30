/// The scope of one predicate in the gate's checked temporal declaration.
@_documentation(visibility: internal)
public enum _TemporalScope: Sendable {
    case state
    case move
    /// An externally supplied predicate can inspect both arguments on either query.
    case predicate
}

/// The outer conjunction and its optional per-ID labels share a single binding order.
@_documentation(visibility: internal)
public typealias _TemporalBinding<Snapshot: Sendable> = (
    condition: TemporalCondition<_TemporalPredicate<Snapshot>>, ids: [String]?
)

/// One column of a bound declaration. A getter returns its columns in authored
/// order. Copies and physical occurrences select their own rows independently.
@_documentation(visibility: internal)
public struct _TemporalPredicate<Snapshot: Sendable>: Sendable {
    let scope: _TemporalScope
    // A holder can suppress a member turn for lack of room. Its absence
    // in the parent row alone does not establish local enabledness.
    let needsReadiness: Bool
    let column: Int
    fileprivate let binding: TemporalDeclaration?
    let read: @Sendable (Snapshot, Snapshot, _AuthoredCursor.Query) throws -> [Bool]

    public init(_ predicate: @escaping @Sendable (Snapshot, Snapshot, _AuthoredCursor.Query) throws -> Bool) {
        self.init(scope: .predicate, column: 0, binding: nil) { [try predicate($0, $1, $2)] }
    }

    private init(scope: _TemporalScope, column: Int, binding: TemporalDeclaration?, needsReadiness: Bool = false,
                 read: @escaping @Sendable (Snapshot, Snapshot, _AuthoredCursor.Query) throws -> [Bool]) {
        self.scope = scope
        self.needsReadiness = needsReadiness
        self.column = column
        self.binding = binding
        self.read = read
    }

    public static func bind(
        _ shape: TemporalCondition<_TemporalScope>, needsReadiness: Bool = false,
        _ getter: @escaping @Sendable (Snapshot, Snapshot, _AuthoredCursor.Query) throws -> TemporalProperty
    ) -> TemporalCondition<Self> {
        let declaration = shape.predicates.count > 1 ? TemporalDeclaration() : nil
        var index = 0
        return shape.map { scope in
            defer { index += 1 }
            return Self(scope: scope, column: index, binding: declaration, needsReadiness: needsReadiness) { start, end, query in
                try getter(start, end, query).predicates
            }
        }
    }

    /// One TotalMap getter supplies every column for this observation.
    /// Domain binding uses the checked keys and never evaluates its values.
    public static func keyed<IDs: Sequence>(
        ids: IDs, needsReadiness: Bool = false,
        word: (Self) -> TemporalCondition<Self>,
        _ getter: @escaping @Sendable (Snapshot, _AuthoredCursor.Query) throws -> TotalMap<IDs.Element, Bool>
    ) -> _TemporalBinding<Snapshot> where IDs.Element: Hashable & Sendable {
        let keys = _claimIds(Set(ids))
        let declaration = keys.count > 1 ? TemporalDeclaration() : nil
        let read: @Sendable (Snapshot, Snapshot, _AuthoredCursor.Query) throws -> [Bool] = { state, _, query in
            let values = try getter(state, query)
            guard values.count == keys.count else { throw ExplorationError.temporalDomainMismatch }
            return try keys.map { key in
                guard let value = values.storage[key] else { throw ExplorationError.temporalDomainMismatch }
                return value
            }
        }
        let members = keys.indices.map { index in
            word(Self(scope: .state, column: index, binding: declaration, needsReadiness: needsReadiness, read: read))
        }
        return (.all(members), keys.map { _reportValue($0) })
    }

    /// A dynamic @Eventually dictionary supplies both presence and satisfaction
    /// for each possible key. Missing keys make neither predicate true.
    public static func keyed<IDs: Sequence>(
        ids: IDs, needsReadiness: Bool = false,
        _ getter: @escaping @Sendable (Snapshot, _AuthoredCursor.Query) throws -> [IDs.Element: Bool]
    ) -> _TemporalBinding<Snapshot> where IDs.Element: Hashable & Sendable {
        let keys = _claimIds(Set(ids))
        let condition = bind(.all(keys.map { _ in .eventuallyIfEver(.state, .state) }), needsReadiness: needsReadiness) { state, _, query in
            let values = try getter(state, query)
            return .all(keys.map { key in
                guard let value = values[key] else { return .eventuallyIfEver(false, false) }
                return .eventuallyIfEver(true, value)
            })
        }
        return (condition, keys.map { _reportValue($0) })
    }

    func project<Root: Sendable>(
        collecting owner: (@Sendable (Root, Root) -> _AuthoredEnabledness.Binding?)? = nil,
        _ values: @escaping @Sendable (Root, Root) throws -> (Snapshot, Snapshot)
    ) -> _TemporalPredicate<Root> {
        project { start, end, query in
            let reading = owner.map { _AuthoredCursor.Query(binding: $0(start, end)) } ?? query
            let pair = try values(start, end)
            return (pair.0, pair.1, reading)
        }
    }

    func project<Root: Sendable>(
        _ values: @escaping @Sendable (Root, Root, _AuthoredCursor.Query) throws -> (Snapshot, Snapshot, _AuthoredCursor.Query)
    ) -> _TemporalPredicate<Root> {
        _TemporalPredicate<Root>(scope: scope, column: column, binding: binding, needsReadiness: needsReadiness) { start, end, query in
            let (before, after, reading) = try values(start, end, query)
            return try read(before, after, reading)
        }
    }

    public func callAsFunction(_ before: Snapshot, _ after: Snapshot, reading query: _AuthoredCursor.Query) throws -> Bool {
        try read(before, after, query)[column]
    }
}

private final class TemporalDeclaration: Sendable {}

/// A row is an actual arrival or move ordinal, never a state hash.
/// A one-predicate getter needs no sibling evidence.
struct TemporalReadings: Sendable {
    private var values: [Int: [ObjectIdentifier: [Bool]]] = [:]

    var isEmpty: Bool { values.isEmpty }

    mutating func answer<State: Sendable>(_ predicate: _TemporalPredicate<State>, at row: Int,
                                          _ before: State, _ after: State, reading query: _AuthoredCursor.Query) throws -> Bool {
        guard let declaration = predicate.binding else { return try predicate(before, after, reading: query) }
        let key = ObjectIdentifier(declaration)
        if let columns = values[row]?[key] { return columns[predicate.column] }
        let columns = try predicate.read(before, after, query)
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
        map { predicate in _TemporalPredicate { before, after, _ in try predicate(before, after) } }
    }

    @_documentation(visibility: internal)
    public func _predicates<Value: Sendable>() -> TemporalCondition<@Sendable (Value, Value) throws -> Bool>
        where Expression == _TemporalPredicate<Value> {
        map { predicate in { @Sendable first, second in try predicate(first, second, reading: .observation) } }
    }
}

extension TemporalCondition where Expression == Bool {
    /// Reading the declaration at a single endpoint is a stutter.
    public static func alwaysStep<Value: Equatable & Sendable>(
        on value: Value, _ predicate: (Value, Value) -> Bool
    ) -> Self {
        _alwaysStep(on: value, next: value, predicate)
    }

    /// The compiler binds both expressions at the selection site. The
    /// relation keeps its lexical receiver, including private helpers.
    @_documentation(visibility: internal)
    public static func _alwaysStep<Value: Equatable & Sendable>(
        on value: Value, next: Value, _ predicate: (Value, Value) -> Bool
    ) -> Self {
        .always(value == next || predicate(value, next))
    }
}
