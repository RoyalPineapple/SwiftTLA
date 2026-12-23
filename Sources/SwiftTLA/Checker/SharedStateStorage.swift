/// A value whose copies can share one heap storage: a collection, or a map. Two equal values of such a type reached
/// on different paths are separate objects until something makes one the other. The checker does that with a
/// `StateStorageSharing` when it queues a state, so a queue of states that differ in a few fields keeps one copy of
/// every equal part.
@_documentation(visibility: internal)
public protocol _SharedStateStorage: Hashable {
    /// The same value, its parts that are themselves shared storage replaced by `sharing`'s copies.
    func _sharingParts(_ sharing: inout StateStorageSharing) -> Self
}

/// One table per storage type of the values the checker has queued since the last `removeAll()`. `share(_:)` returns
/// the table's equal value, whose storage is already held, or keeps the new value as that type's copy.
///
/// It changes no value: `share(x) == x` always, so states, identities and results are what they were.
@_documentation(visibility: internal)
public struct StateStorageSharing {
    private final class Table<Value: Hashable> {
        var values: Set<Value> = []
    }

    private var tables: [ObjectIdentifier: AnyObject] = [:]
    /// Values found equal to a kept copy, and values kept as new copies. Measurement only.
    public private(set) var shared = 0
    public private(set) var kept = 0

    public init() {}

    public mutating func share<Value: _SharedStateStorage>(_ value: Value) -> Value {
        let key = ObjectIdentifier(Value.self)
        let table: Table<Value>
        if let existing = tables[key] {
            table = unsafeDowncast(existing, to: Table<Value>.self)
        } else {
            table = Table()
            tables[key] = table
        }
        if let index = table.values.firstIndex(of: value) {
            shared += 1
            return table.values[index]
        }
        kept += 1
        let parts = value._sharingParts(&self)
        table.values.insert(parts)
        return parts
    }

    /// A value with no storage to share is its own copy.
    @_disfavoredOverload
    public mutating func share<Value>(_ value: Value) -> Value { value }

    /// `Element` is known only as a type parameter, so the part is opened from an existential: once per new value.
    fileprivate mutating func shareOpened<Element>(_ element: Element) -> Element {
        guard let storage = element as? any _SharedStateStorage else { return element }
        return share(storage) as! Element
    }

    fileprivate static func holdsStorage<Element>(_: Element.Type) -> Bool {
        Element.self is any _SharedStateStorage.Type
    }

    /// Forget every kept copy. The values already handed out keep their storage.
    public mutating func removeAll() {
        tables.removeAll(keepingCapacity: true)
    }
}

@_documentation(visibility: internal)
extension Set: _SharedStateStorage {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self {
        guard StateStorageSharing.holdsStorage(Element.self) else { return self }
        var parts = Set(minimumCapacity: count)
        for element in self { parts.insert(sharing.shareOpened(element)) }
        return parts
    }
}

@_documentation(visibility: internal)
extension Array: _SharedStateStorage where Element: Hashable {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self {
        guard StateStorageSharing.holdsStorage(Element.self) else { return self }
        return map { sharing.shareOpened($0) }
    }
}

@_documentation(visibility: internal)
extension Dictionary: _SharedStateStorage where Value: Hashable {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self {
        guard StateStorageSharing.holdsStorage(Value.self) else { return self }
        return mapValues { sharing.shareOpened($0) }
    }
}

@_documentation(visibility: internal)
extension TotalMap: _SharedStateStorage where Value: Hashable {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self {
        guard StateStorageSharing.holdsStorage(Value.self) else { return self }
        return mapValues { sharing.shareOpened($0) }
    }
}

@_documentation(visibility: internal)
extension Optional: _SharedStateStorage where Wrapped: _SharedStateStorage {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self {
        map { sharing.share($0) }
    }
}

@_documentation(visibility: internal)
extension _NativeSet: _SharedStateStorage {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self { self }
}

@_documentation(visibility: internal)
extension _NativeDictionary: _SharedStateStorage {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self { self }
}

@_documentation(visibility: internal)
extension ZeroBasedSequence: _SharedStateStorage {
    public func _sharingParts(_ sharing: inout StateStorageSharing) -> Self { self }
}
