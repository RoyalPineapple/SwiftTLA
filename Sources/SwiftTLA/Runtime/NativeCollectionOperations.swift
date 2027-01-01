@_documentation(visibility: internal)
@inlinable public func _nativeSetContains<Members: SetAlgebra>(_ members: Members, _ member: Members.Element) -> Bool {
    members.contains(member)
}

@_documentation(visibility: internal)
@inlinable public func _nativeMap<Values: Sequence, Result>(
    _ values: Values, _ transform: (Values.Element) throws -> Result
) rethrows -> [Result] {
    try values.map(transform)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElement<Element: Sendable>(_ sequence: [Element], at index: Int) throws -> Element {
    try _NativeMachineOperations.sequenceElement(sequence, at: index)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceHead<Element: Sendable>(_ sequence: [Element]) throws -> Element {
    try _NativeMachineOperations.sequenceHead(sequence)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElements<Element: Sendable>(_ function: [Int: Element]) throws -> [Element] {
    try _NativeMachineOperations.sequenceElements(function)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElements<Element: Hashable & Sendable>(
    _ function: ZeroBasedSequence<Element>
) throws -> [Element] {
    try _NativeMachineOperations.sequenceElements(function)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceOffsets(length: Int) -> Range<Int> {
    _NativeMachineOperations.sequenceOffsets(length: length)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionValue<Function: _NativeFunctionStorage & Sendable>(
    at key: Function.Key, in function: Function
) throws -> Function.Value {
    try _NativeMachineOperations.functionValue(at: key, in: function)
}

/// A `TotalMap`'s value at `key`: a key outside the map is outside the function's domain, as in the export.
@_documentation(visibility: internal)
@inlinable public func _nativeFunctionValue<Key: Hashable, Value>(at key: Key, in function: TotalMap<Key, Value>) throws -> Value {
    guard let value = function.storage[key] else { throw NativeMachineEvaluationError.functionArgumentOutsideDomain }
    return value
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionUpdated<Function: _NativeFunctionStorage & Sendable>(
    _ function: Function, at key: Function.Key, to value: Function.Value
) -> Function {
    _NativeMachineOperations.functionUpdated(function, at: key, to: value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDictionary<Entries: Sequence, Key: Hashable, Value>(
    _ entries: Entries, as _: [Key: Value].Type
) -> [Key: Value] where Entries.Element == (Key, Value) {
    Dictionary(uniqueKeysWithValues: entries)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDictionary<Entries: Sequence, Key: _NativeSetIdentity, Value: _NativeSetIdentity>(
    _ entries: Entries, as _: _NativeDictionary<Key, Value>.Type
) -> _NativeDictionary<Key, Value> where Entries.Element == (Key.IdentifiedValue, Value.IdentifiedValue) {
    _NativeDictionary(uniqueKeysWithValues: entries)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDictionary<Entries: Sequence, Value: TLAValueType & Hashable>(
    _ entries: Entries, as _: ZeroBasedSequence<Value>.Type
) -> ZeroBasedSequence<Value> where Entries.Element == (Int, Value) {
    ZeroBasedSequence(uniqueKeysWithValues: entries)
}
