/// A map whose keys never change. Every key has a value, so `map[key]` returns the value, not an optional.
///
/// It exports to TLA+ as a function: `TotalMap(keys: nodes) { _ in 0 }` is `[n \in nodes |-> 0]` and
/// `counts[node] = 1` is `[counts EXCEPT ![node] = 1]`. A read or a write with a key that is not in the map crashes.
public struct TotalMap<Key: Hashable, Value> {
    // Inlinable, with the members below, so that a model's own module specializes them for its key and value
    // types: a generated step builds and writes total maps, and the unspecialized code looks up generic metadata.
    @usableFromInline var storage: [Key: Value]

    @inlinable init(storage: [Key: Value]) {
        self.storage = storage
    }

    /// The map that gives each of `keys` the value `value(key)`.
    @inlinable
    public init<Keys: Sequence>(keys: Keys, _ value: (Key) -> Value) where Keys.Element == Key {
        var storage: [Key: Value] = [:]
        storage.reserveCapacity(keys.underestimatedCount)
        // A repeated key keeps its first value. The defaulted subscript computes `value(key)` only for a new key and
        // finds the key's slot once.
        func keep(_: inout Value) {}
        for key in keys { keep(&storage[key, default: value(key)]) }
        self.init(storage: storage)
    }

    /// The map that gives each of `keys` the same value. Disfavored so that a trailing closure,
    /// `TotalMap(keys: nodes) { $0 * 2 }`, computes each value rather than becoming the value.
    @_disfavoredOverload @inlinable
    public init<Keys: Sequence>(keys: Keys, repeating value: Value) where Keys.Element == Key {
        self.init(keys: keys) { _ in value }
    }

    /// The map that gives each case of `Key` the value `value(key)`.
    @inlinable
    public init(_ value: (Key) -> Value) where Key: CaseIterable {
        self.init(keys: Key.allCases, value)
    }

    /// The map that gives each case of `Key` the same value.
    @_disfavoredOverload @inlinable
    public init(repeating value: Value) where Key: CaseIterable {
        self.init(keys: Key.allCases, repeating: value)
    }

    /// The map with exactly the entries of `entries`: for a map written out entry by entry outside a model, such as
    /// a configuration value, `TotalMap(["small": 3, "big": 5])`.
    @inlinable
    public init(_ entries: [Key: Value]) {
        self.init(storage: entries)
    }

    /// The value of `key`. A key outside the map is a precondition failure, when read and when written.
    @inlinable
    public subscript(key: Key) -> Value {
        get {
            guard let value = storage[key] else { preconditionFailure(Self.missing(key)) }
            return value
        }
        set {
            guard let index = storage.index(forKey: key) else { preconditionFailure(Self.missing(key)) }
            storage.values[index] = newValue
        }
        // A nested write such as `inboxes[node].insert(message)` changes the stored value in place. Through `get`
        // and `set` it would copy the whole nested collection first.
        _modify {
            guard let index = storage.index(forKey: key) else { preconditionFailure(Self.missing(key)) }
            yield &storage.values[index]
        }
    }

    /// The keys, fixed when the map was made.
    @inlinable public var keys: Set<Key> { Set(storage.keys) }

    /// The values, in no particular order.
    @inlinable public var values: [Value] { Array(storage.values) }

    @inlinable public var count: Int { storage.count }

    /// The map with the same keys, each value transformed.
    public func mapValues<T>(_ transform: (Value) -> T) -> TotalMap<Key, T> {
        TotalMap<Key, T>(storage: storage.mapValues(transform))
    }

    @usableFromInline static func missing(_ key: Key) -> String {
        "TotalMap has no key \(key). A total map keeps the keys it was made with."
    }
}

extension TotalMap where Value: Hashable {
    /// Every total map from `keys` to `values`: TLA+ `[keys -> values]`, as `Dictionary.all(from:to:)`.
    /// `#anyOf(TotalMap.all(from: nodes, to: [true, false]))` starts a model in each of them.
    @inlinable
    public static func all<Keys: Sequence, Values: Sequence>(from keys: Keys, to values: Values) -> Set<TotalMap>
    where Keys.Element == Key, Values.Element == Value {
        Set(Dictionary.all(from: keys, to: values).map { TotalMap(storage: $0) })
    }
}

extension TotalMap: Equatable where Value: Equatable {}
extension TotalMap: Hashable where Value: Hashable {}
extension TotalMap: Sendable where Key: Sendable, Value: Sendable {}

extension TotalMap: CustomStringConvertible {
    /// The keys in order, and each value by its own name, as a report shows any dictionary.
    public var description: String { _reportValue(storage) }
}

extension TotalMap: FormalDictionaryValue where Key: TLAValueType, Value: TLAValueType {}

extension TotalMap: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible
where Key: TLAValueType, Value: TLAValueType {
    /// The map with no keys, the function on the empty set.
    public static var defaultValue: Self { Self(storage: [:]) }
    public static var formalValueShape: FormalValueShape {
        .function(key: Key.formalValueShape, value: Value.formalValueShape)
    }
    @inlinable public static var _formalKind: _FormalKind { .function }

    public var sourceIssue: SourceModelIssue? { storage.sourceIssue }

    public var tlaValue: TLAValue { storage.tlaValue }

    public init?(formalValue: TLAValue) {
        guard let storage = [Key: Value](formalValue: formalValue) else { return nil }
        self.init(storage: storage)
    }
}

// These two overloads carry the same `TLAValueType` requirements as the general
// `_nativeCheckedProjection<Source, Target>`, so Swift ranks them as more specific and picks them for a total map.
// Without the requirements neither overload is more specific than the other, Swift picks the general one, and
// every generated step converted each total map through its formal value and back.
// Each overload keeps the general overload's refusal of a map with a `sourceIssue`, such as two distinct Swift keys
// with one formal value, and skips only the formal round trip, which cannot change storage that is handed over as is.

/// The same entries as the Swift dictionary the generated machine computes with.
@_documentation(visibility: internal)
public func _nativeCheckedProjection<Key, Value>(_ source: TotalMap<Key, Value>) throws -> [Key: Value]
where Key: TLAValueType, Value: TLAValueType {
    try _refuseSourceIssue(source.storage)
    return source.storage
}

/// The total map on the keys of the Swift dictionary the generated machine computes with.
@_documentation(visibility: internal)
public func _nativeCheckedProjection<Key, Value>(_ source: [Key: Value]) throws -> TotalMap<Key, Value>
where Key: TLAValueType, Value: TLAValueType {
    try _refuseSourceIssue(source)
    return TotalMap(storage: source)
}

/// The Swift dictionaries the generated machine computes with, for an array of total maps, such as a configuration
/// field `[TotalMap<String, Int>]`.
@_documentation(visibility: internal)
public func _nativeCheckedProjection<Key, Value>(_ source: [TotalMap<Key, Value>]) throws -> [[Key: Value]]
where Key: TLAValueType, Value: TLAValueType {
    try source.map { try _refuseSourceIssue($0.storage); return $0.storage }
}

/// The total maps on the keys of an array of the Swift dictionaries the generated machine computes with.
@_documentation(visibility: internal)
public func _nativeCheckedProjection<Key, Value>(_ source: [[Key: Value]]) throws -> [TotalMap<Key, Value>]
where Key: TLAValueType, Value: TLAValueType {
    try source.map { try _refuseSourceIssue($0); return TotalMap(storage: $0) }
}

/// Throws what the general `_nativeCheckedProjection` throws for a dictionary with a `sourceIssue`.
private func _refuseSourceIssue<Key, Value>(_ storage: [Key: Value]) throws
where Key: TLAValueType, Value: TLAValueType {
    guard storage.sourceIssue == nil else {
        throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: [Key: Value].self))
    }
}

/// Sums a total map over a finite domain, as `sum` does for a dictionary.
public func sum<Key: Hashable>(_ function: TotalMap<Key, Int>, over domain: Set<Key>) -> Int {
    sum(function.storage, over: domain)
}

/// Applies one generated refinement mapping to a function whose abstract field is a total map.
@inlinable
public func _refinementFunction<Source: Sequence, SourceKey, SourceValue, Key: Hashable, Value>(
    _ function: Source, key: (SourceKey) throws -> Key, value: (SourceValue) throws -> Value
) rethrows -> TotalMap<Key, Value> where Source.Element == (key: SourceKey, value: SourceValue) {
    var entries: [Key: Value] = [:]
    for entry in function { entries[try key(entry.key)] = try value(entry.value) }
    return TotalMap(entries)
}

/// A function-valued field handed to an abstract model that stores it as a dictionary.
@_documentation(visibility: internal)
@inlinable public func _refinementField<Key, Value>(_ value: [Key: Value]) -> [Key: Value] { value }

/// A function-valued field handed to an abstract model that stores it as a total map.
@_documentation(visibility: internal)
public func _refinementField<Key, Value>(_ value: [Key: Value]) -> TotalMap<Key, Value> {
    TotalMap(storage: value)
}

/// Translate the formal labels of a process family to the target's typed positions.
/// The generated refinement check performs the same conversion with a throwing lookup.
public func formalProjection<Key, Step: RawRepresentable>(_ labels: [Key: String]) -> [Key: Step]
where Step.RawValue == String {
    labels.mapValues { label in
        guard let step = Step(rawValue: label) else { preconditionFailure("Unknown step label \(label).") }
        return step
    }
}

public func formalProjection<Key, Step: RawRepresentable>(_ labels: TotalMap<Key, String>) -> [Key: Step]
where Step.RawValue == String {
    formalProjection(labels.storage)
}

extension TotalMap: _QueuedValue where Key: _QueuedValue, Value: _QueuedValue {
    public func _queuedEncode(into writer: inout _QueuedStateWriter) throws {
        try storage._queuedEncode(into: &writer)
    }
    public static func _queuedDecode(from reader: inout _QueuedStateReader) throws -> Self {
        Self(storage: try [Key: Value]._queuedDecode(from: &reader))
    }
}
