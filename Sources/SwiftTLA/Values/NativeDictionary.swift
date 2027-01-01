/// A finite mapping that uses the declared model identity of both keys and values.
package typealias FormalDictionary<Key: FormalCollectionElement, Value: FormalCollectionElement> = _NativeDictionary<Key, Value>

extension _NativeDictionary: FormalDictionaryValue where Key: TLAValueType & Hashable, Value: TLAValueType {}

/// Mutable function storage shared by standard and generated native dictionaries.
@_documentation(visibility: internal)
public protocol _NativeFunctionStorage {
    associatedtype Key
    associatedtype Value
    subscript(key: Key) -> Value? { get }
    /// Generated code's write, which may add or remove a key: a `ZeroBasedSequence` offers no such write to authors.
    subscript(_storage key: Key) -> Value? { get set }
    init()
    @discardableResult
    mutating func _updateValue(_ value: Value, forKey key: Key) -> Value?
    /// Replaces the value of a key the function already maps, in place; an absent key leaves it unchanged.
    mutating func replaceValue(_ value: Value, forKey key: Key)
}

extension Dictionary: _NativeFunctionStorage {
    @inlinable public subscript(_storage key: Key) -> Value? {
        get { self[key] }
        set { self[key] = newValue }
    }
    @inlinable @discardableResult public mutating func _updateValue(_ value: Value, forKey key: Key) -> Value? {
        updateValue(value, forKey: key)
    }
    @inlinable public mutating func replaceValue(_ value: Value, forKey key: Key) {
        if let index = index(forKey: key) { values[index] = value }
    }
}

/// Key identity used when counting and building distinct finite functions.
@_documentation(visibility: internal)
public protocol _NativeFiniteFunction: _NativeFunctionStorage {
    associatedtype KeySet: Collection & SetAlgebra where KeySet.Element == Key
}

extension Dictionary: _NativeFiniteFunction where Value: Hashable {
    public typealias KeySet = Set<Key>
}

/// A typed dictionary whose key and value identity come from resolved compiler fields.
@_documentation(visibility: internal)
public struct _NativeDictionary<KeyIdentity: _NativeSetIdentity, ValueIdentity: _NativeSetIdentity>:
    Hashable, Sendable, Sequence, ExpressibleByDictionaryLiteral, _NativeFiniteFunction {
    @inlinable public subscript(_storage key: Key) -> Value? {
        get { self[key] }
        set { self[key] = newValue }
    }
    @inlinable @discardableResult public mutating func _updateValue(_ value: Value, forKey key: Key) -> Value? {
        updateValue(value, forKey: key)
    }
    public typealias Key = KeyIdentity.IdentifiedValue
    public typealias Value = ValueIdentity.IdentifiedValue
    public typealias KeySet = _NativeSet<KeyIdentity>
    public typealias Element = (key: Key, value: Value)

    @usableFromInline package typealias StoredKey = _NativeIdentityKey<KeyIdentity>
    @usableFromInline package var storage: [StoredKey: Value]

    // `@inlinable` so a generated model's module specialises lookups and updates for its key and
    // value types (see `_NativeSet`).
    @inlinable public init() { storage = [:] }
    @inlinable public init<S: Sequence>(uniqueKeysWithValues entries: S) where S.Element == (Key, Value) {
        storage = Dictionary(uniqueKeysWithValues: entries.map { (StoredKey(value: $0.0), $0.1) })
    }
    @inlinable public init(dictionaryLiteral elements: (Key, Value)...) {
        storage = [:]
        for (key, value) in elements { updateValue(value, forKey: key) }
    }
    @inlinable public var count: Int { storage.count }
    @inlinable public var isEmpty: Bool { storage.isEmpty }
    @inlinable public var keys: _NativeSet<KeyIdentity> { _NativeSet(storage.keys.map(\.value)) }
    @inlinable public var values: [Value] { Array(storage.values) }
    @inlinable public subscript(key: Key) -> Value? {
        get { storage[StoredKey(value: key)] }
        set { storage[StoredKey(value: key)] = newValue }
    }
    @inlinable @discardableResult
    public mutating func updateValue(_ value: Value, forKey key: Key) -> Value? {
        storage.updateValue(value, forKey: StoredKey(value: key))
    }
    @inlinable @discardableResult
    public mutating func removeValue(forKey key: Key) -> Value? {
        storage.removeValue(forKey: StoredKey(value: key))
    }
    @inlinable public mutating func replaceValue(_ value: Value, forKey key: Key) {
        if let index = storage.index(forKey: StoredKey(value: key)) { storage.values[index] = value }
    }
    public struct Iterator: IteratorProtocol, Sequence, Sendable {
        @usableFromInline package var base: Dictionary<StoredKey, Value>.Iterator

        @inlinable package init(_ dictionary: _NativeDictionary) {
            base = dictionary.storage.makeIterator()
        }

        @inlinable public mutating func next() -> _NativeDictionary.Element? {
            guard let entry = base.next() else { return nil }
            return (entry.key.value, entry.value)
        }
    }

    @inlinable public func makeIterator() -> Iterator { Iterator(self) }

    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, value) in lhs.storage {
            guard let other = rhs.storage[key], ValueIdentity.equal(value, other) else { return false }
        }
        return true
    }
    @inlinable public func hash(into hasher: inout Hasher) {
        // Every `Hasher()` in a process starts in the same state, so a copy of one is a fresh hasher.
        let fresh = Hasher()
        var unordered = 0
        for (key, value) in storage {
            var entryHasher = fresh
            KeyIdentity.hash(key.value, into: &entryHasher)
            ValueIdentity.hash(value, into: &entryHasher)
            unordered ^= entryHasher.finalize()
        }
        hasher.combine(count)
        hasher.combine(unordered)
    }
}

extension _NativeDictionary {
    /// The same entries under this dictionary's key identity, or nil when two
    /// source keys are one key under it.
    @inlinable
    package init?<SourceKey, SourceValue>(relabeling source: _NativeDictionary<SourceKey, SourceValue>)
    where SourceKey.IdentifiedValue == Key, SourceValue.IdentifiedValue == Value {
        self.init()
        storage.reserveCapacity(source.count)
        for (key, value) in source where updateValue(value, forKey: key) != nil { return nil }
    }
}

extension _NativeDictionary: _NativeSetIdentity, FormalCollectionElement
where KeyIdentity: FormalCollectionElement, ValueIdentity: FormalCollectionElement {
    @inlinable public static func equal(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }
    @inlinable public static func hash(_ value: Self, into hasher: inout Hasher) { hasher.combine(value) }
}

extension _NativeDictionary: TLAValueType, TLAValueConvertible, TypedExpression, StateExprConvertible
where KeyIdentity.IdentifiedValue: TLAValueType, ValueIdentity.IdentifiedValue: TLAValueType {
    public static var defaultValue: Self { [:] }
    public static var formalValueShape: FormalValueShape {
        .function(key: Key.formalValueShape, value: Value.formalValueShape)
    }
    @inlinable public static var _formalKind: _FormalKind { .function }

    public var sourceIssue: SourceModelIssue? {
        for (key, value) in self {
            if let issue = key.sourceIssue ?? value.sourceIssue { return issue }
        }
        guard Set(keys.map(\.tlaValue)).count == count else {
            return .formalDeclaration(kind: "dictionary", name: nil,
                problem: "distinct Swift keys have the same formal value")
        }
        return nil
    }

    public var tlaValue: TLAValue {
        .function(reduce(into: [:]) { $0[$1.key.tlaValue] = $1.value.tlaValue })
    }

    /// Keys are distinct under the key identity, so equal counts and matching entries are function equality.
    @inlinable public static func _formallyEqual(_ lhs: Self, _ rhs: Self) -> Bool { lhs == rhs }

    @inlinable public static func _formalHash(_ value: Self, into hasher: inout Hasher) {
        let fresh = Hasher()
        var unordered = 0
        for (key, entry) in value.storage {
            var entryHasher = fresh
            Key._formalHash(key.value, into: &entryHasher)
            Value._formalHash(entry, into: &entryHasher)
            unordered ^= entryHasher.finalize()
        }
        _FormalHash.function(count: value.count, unordered: unordered, into: &hasher)
    }

    public init?(formalValue: TLAValue) {
        guard case .function(let entries) = formalValue else { return nil }
        self.init()
        for (rawKey, rawValue) in entries {
            guard let key = Key(formalValue: rawKey), key.preservesFormalValue(rawKey),
                  let value = Value(formalValue: rawValue), value.preservesFormalValue(rawValue),
                  updateValue(value, forKey: key) == nil else { return nil }
        }
    }
}

extension _NativeDictionary: _SourceValueEquality
where KeyIdentity: FormalCollectionElement, ValueIdentity: FormalCollectionElement {
    package func sourceEquals(_ other: Self) -> Bool {
        guard count == other.count else { return false }
        for (key, value) in storage {
            guard let index = other.storage.index(forKey: key) else { return false }
            let entry = other.storage[index]
            guard sourceValuesEqual(key.value, entry.key.value),
                  sourceValuesEqual(value, entry.value) else { return false }
        }
        return true
    }
}
