/// The operation selected by a pending collection write position.
@_documentation(visibility: internal)
public protocol _NativeFieldCollectionMutation {
    associatedtype Element: Sendable
    associatedtype Collection: Sendable
    static func _apply(_ element: Element, to collection: inout Collection)
}

@_documentation(visibility: internal)
public enum _NativeFieldSetInsertion<Member: Hashable & Sendable>: _NativeFieldCollectionMutation {
    public typealias Element = Member
    public typealias Collection = Set<Member>

    @inlinable public static func _apply(_ element: Member, to collection: inout Collection) {
        _ = _nativeSetInsert(&collection, element)
    }
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldInsert<Occurrence: _NativeFieldBinarySite, Element: Hashable & Sendable>(
    _ collection: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ member: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Set<Element>, Occurrence>>
where Occurrence.Left.Value == Set<Element>, Occurrence.Right.Value == Element {
    var result = collection.value
    _NativeFieldSetInsertion._apply(member.value, to: &result)
    return _NativeFieldValue(result)
}

@_documentation(visibility: internal)
public enum _NativeFieldSetRemoval<Member: Hashable & Sendable>: _NativeFieldCollectionMutation {
    public typealias Element = Member
    public typealias Collection = Set<Member>

    @inlinable public static func _apply(_ element: Member, to collection: inout Collection) {
        _nativeSetRemove(&collection, element)
    }
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldRemove<Occurrence: _NativeFieldBinarySite, Element: Hashable & Sendable>(
    _ collection: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ member: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Set<Element>, Occurrence>>
where Occurrence.Left.Value == Set<Element>, Occurrence.Right.Value == Element {
    var result = collection.value
    _NativeFieldSetRemoval._apply(member.value, to: &result)
    return _NativeFieldValue(result)
}

@_documentation(visibility: internal)
public enum _NativeFieldSequenceAppend<Member: Sendable>: _NativeFieldCollectionMutation {
    public typealias Element = Member
    public typealias Collection = [Member]

    @inlinable public static func _apply(_ element: Member, to collection: inout Collection) {
        _nativeSequenceAppendInPlace(&collection, element)
    }
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldAppend<Occurrence: _NativeFieldBinarySite, Element: Sendable>(
    _ collection: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ member: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<[Element], Occurrence>>
where Occurrence.Left.Value == [Element], Occurrence.Right.Value == Element {
    var result = collection.value
    _NativeFieldSequenceAppend._apply(member.value, to: &result)
    return _NativeFieldValue(result)
}
