@_documentation(visibility: internal)
@inlinable public func _nativeIntegerRange(_ lower: Int, _ upper: Int) throws -> Set<Int> {
    try _NativeMachineOperations.integerRange(lower, upper)
}

@_documentation(visibility: internal)
@inlinable public func _nativeEqual<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs == rhs }

@_documentation(visibility: internal)
@inlinable public func _nativeLess<Value: Comparable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs < rhs }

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
