@_documentation(visibility: internal)
@inlinable public func _nativeIntSubtract(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.subtract(lhs, rhs)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntMultiply(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.multiply(lhs, rhs)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntDivide(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.divide(lhs, rhs)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntModulo(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.modulo(lhs, rhs)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntSwiftQuotient(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.swiftQuotient(lhs, rhs)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntSwiftRemainder(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.swiftRemainder(lhs, rhs)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntNegate(_ value: Int) throws -> Int {
    try _NativeMachineOperations.negate(value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntegerRangeBounds(_ lower: Int, _ upper: Int) throws -> ClosedRange<Int>? {
    try _NativeMachineOperations.integerRangeBounds(lower, upper)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntegerRange(_ lower: Int, _ upper: Int) throws -> Set<Int> {
    try _NativeMachineOperations.integerRange(lower, upper)
}

@_documentation(visibility: internal)
@inlinable public func _nativeEqual<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs == rhs }

@_documentation(visibility: internal)
@inlinable public func _nativeLess<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs < rhs }

@_documentation(visibility: internal)
@inlinable public func _nativeLessOrEqual<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs <= rhs }

@_documentation(visibility: internal)
@inlinable public func _nativeGreater<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs > rhs }

@_documentation(visibility: internal)
@inlinable public func _nativeGreaterOrEqual<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs >= rhs }

@_documentation(visibility: internal)
public func _nativeCheckedProjection<Source: TLAValueType, Target: TLAValueType>(_ source: Source) throws -> Target {
    try _NativeMachineOperations.checkedProjection(source)
}

@_documentation(visibility: internal)
public func _nativeCheckedProjection<SourceKey, SourceValue, TargetKey, TargetValue>(
    _ source: _NativeDictionary<SourceKey, SourceValue>
) throws -> _NativeDictionary<TargetKey, TargetValue>
where SourceKey.IdentifiedValue == TargetKey.IdentifiedValue,
    SourceValue.IdentifiedValue == TargetValue.IdentifiedValue,
    SourceKey.IdentifiedValue: TLAValueType, SourceValue.IdentifiedValue: TLAValueType {
    try _NativeMachineOperations.checkedProjection(source)
}

@_documentation(visibility: internal)
public func _nativeCheckedProjection<SourceMember, TargetMember>(
    _ source: _NativeSet<SourceMember>
) throws -> _NativeSet<TargetMember>
where SourceMember.IdentifiedValue == TargetMember.IdentifiedValue, SourceMember.IdentifiedValue: TLAValueType {
    try _NativeMachineOperations.checkedProjection(source)
}

@_documentation(visibility: internal)
public func _nativeValidateViewInitialValue<Value: TLAValueType>(_ value: Value, path: String) throws {
    try _NativeMachineOperations._validateViewInitialValue(value, path: path)
}

@_documentation(visibility: internal)
public func _nativeAuthoredString(_ source: _NativeString) throws -> String {
    try _NativeMachineOperations.authoredString(source)
}

@_documentation(visibility: internal)
public func _nativeFormalStringKeyedDictionary<Value>(_ source: [String: Value]) throws -> [_NativeString: Value] {
    try _NativeMachineOperations.formalStringKeyedDictionary(source)
}

@_documentation(visibility: internal)
public func _nativeAuthoredStringKeyedDictionary<Value>(_ source: [_NativeString: Value]) throws -> [String: Value] {
    try _NativeMachineOperations.authoredStringKeyedDictionary(source)
}

@_documentation(visibility: internal)
public func _nativeAuthoredSet<Identity: _NativeSetIdentity>(_ source: _NativeSet<Identity>) throws -> Set<Identity.IdentifiedValue>
where Identity.IdentifiedValue: Hashable {
    try _NativeMachineOperations.authoredSet(source)
}

@_documentation(visibility: internal)
public func _nativeRefinementRawValue<Target: RawRepresentable>(_ raw: Target.RawValue) throws -> Target {
    try _NativeMachineOperations.refinementRawValue(raw)
}

@_documentation(visibility: internal)
public func _nativeIntegerSet() throws -> Set<Int> { try _NativeMachineOperations.integerSet() }

@_documentation(visibility: internal)
public func _nativeStringSet<Element: Hashable>() throws -> Set<Element> { try _NativeMachineOperations.stringSet() }

/// How many values the type a check names for a type parameter has, when it lists them.
@_documentation(visibility: internal)
public func _typeArgumentValueCount<Key: TLAKey>(of type: Key.Type) -> Int? {
    try? _NativeMachineOperations.typeParameterValues(of: type).count
}

@_documentation(visibility: internal)
public func _nativeTypeParameterValues<Key: TLAKey>(of type: Key.Type) throws -> Set<Key> {
    try _NativeMachineOperations.typeParameterValues(of: type)
}

@_documentation(visibility: internal)
@inlinable public func _nativeMaximumRecursiveDepth() -> Int { _NativeMachineOperations.maximumRecursiveDepth }
