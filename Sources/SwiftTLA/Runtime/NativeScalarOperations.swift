@_documentation(visibility: internal)
@inlinable public func _nativeIntegerRange(_ lower: Int, _ upper: Int) throws -> Set<Int> {
    try _NativeMachineOperations.integerRange(lower, upper)
}

@_documentation(visibility: internal)
@inlinable public func _nativeEqual<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool { lhs == rhs }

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
