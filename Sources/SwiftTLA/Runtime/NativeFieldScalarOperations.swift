@_documentation(visibility: internal)
@inlinable public func _nativeFieldAdd<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    try _NativeFieldValue(_nativeIntAdd(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldSubtract<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    try _NativeFieldValue(_nativeIntSubtract(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldMultiply<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    try _NativeFieldValue(_nativeIntMultiply(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldQuotient<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    try _NativeFieldValue(_nativeIntSwiftQuotient(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldRemainder<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    try _NativeFieldValue(_nativeIntSwiftRemainder(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldNegate<Occurrence: _NativeFieldUnarySite>(
    _ input: _NativeFieldValue<Occurrence.Operand>, from _: Occurrence.Operand.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>> where Occurrence.Operand.Value == Int {
    try _NativeFieldValue(_nativeIntNegate(input.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldEqual<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value: Equatable, Occurrence.Right.Value == Occurrence.Left.Value {
    _NativeFieldValue(_nativeEqual(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldNotEqual<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value: Equatable, Occurrence.Right.Value == Occurrence.Left.Value {
    _NativeFieldValue(!_nativeEqual(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldLess<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    _NativeFieldValue(_nativeLess(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldLessOrEqual<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    _NativeFieldValue(_nativeLessOrEqual(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldGreater<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    _NativeFieldValue(_nativeGreater(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldGreaterOrEqual<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    _NativeFieldValue(_nativeGreaterOrEqual(left.value, right.value))
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldNot<Occurrence: _NativeFieldUnarySite>(
    _ input: _NativeFieldValue<Occurrence.Operand>, from _: Occurrence.Operand.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>> where Occurrence.Operand.Value == Bool {
    _NativeFieldValue(!input.value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldAndReachesRight<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type, at _: Occurrence.Type
) -> Bool where Occurrence.Left.Value == Bool, Occurrence.Right.Value == Bool {
    left.value
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldOrReachesRight<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type, at _: Occurrence.Type
) -> Bool where Occurrence.Left.Value == Bool, Occurrence.Right.Value == Bool {
    !left.value
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldBooleanLeft<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value == Bool, Occurrence.Right.Value == Bool {
    _NativeFieldValue(left.value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldBooleanRight<Occurrence: _NativeFieldBinarySite>(
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Bool, Occurrence>>
where Occurrence.Left.Value == Bool, Occurrence.Right.Value == Bool {
    _NativeFieldValue(right.value)
}
