/// A generated field projection, paired with the storage declaration checked by the compiler.
@_documentation(visibility: internal)
public protocol _NativeFieldProjection {
    associatedtype Root: Sendable
    associatedtype Value: Sendable
    static func _project(_ state: Root) -> Value
}

/// The terminal publication of a generated field.
@_documentation(visibility: internal)
public protocol _NativeWritableFieldProjection: _NativeFieldProjection {
    static func _assign(_ value: Value, to state: inout Root)
}

/// The declaration or expression occurrence that produced an operand.
@_documentation(visibility: internal)
public protocol _NativeFieldOrigin {
    associatedtype Value: Sendable
}

@_documentation(visibility: internal)
public enum _NativeEntry<Field: _NativeFieldProjection>: _NativeFieldOrigin {
    public typealias Value = Field.Value
}

@_documentation(visibility: internal)
public enum _NativeWrite<Field: _NativeFieldProjection, Position>: _NativeFieldOrigin {
    public typealias Value = Field.Value
}

@_documentation(visibility: internal)
public enum _NativeFieldLiteral<Literal: Sendable, Occurrence>: _NativeFieldOrigin {
    public typealias Value = Literal
}

@_documentation(visibility: internal)
public enum _NativeFieldComputation<Result: Sendable, Occurrence>: _NativeFieldOrigin {
    public typealias Value = Result
}

/// A reached operand. Its origin is preserved until another checked operation produces a result.
@_documentation(visibility: internal)
public struct _NativeFieldValue<Origin: _NativeFieldOrigin>: Sendable {
    @usableFromInline let value: Origin.Value

    @usableFromInline
    init(_ value: Origin.Value) { self.value = value }
}

/// The independently selected input declarations for a binary operation.
@_documentation(visibility: internal)
public protocol _NativeFieldBinarySite {
    associatedtype Left: _NativeFieldOrigin
    associatedtype Right: _NativeFieldOrigin
}

@_documentation(visibility: internal)
public protocol _NativeWritePosition {
    associatedtype Source: _NativeFieldOrigin
    associatedtype Field: _NativeWritableFieldProjection
    associatedtype Next
}

@_documentation(visibility: internal)
public protocol _NativeStartWritePosition: _NativeWritePosition {}

@_documentation(visibility: internal)
public protocol _NativeTerminalWritePosition {}

/// An empty scope that a checked assignment advances by consuming the preceding scope.
@_documentation(visibility: internal)
public struct _NativeFieldScope<Position>: ~Copyable, Sendable {
    @usableFromInline init() {}
}

@_documentation(visibility: internal)
@inlinable public func _nativeCaptureField<Field: _NativeFieldProjection>(
    _ state: borrowing Field.Root, _: Field.Type
) -> _NativeFieldValue<_NativeEntry<Field>> {
    _NativeFieldValue(Field._project(state))
}

@_documentation(visibility: internal)
@inlinable public func _nativeBeginFieldWrites<Position: _NativeStartWritePosition>(
    _: Position.Type
) -> _NativeFieldScope<Position> {
    _NativeFieldScope()
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldLiteral<Value: Sendable, Occurrence>(
    _ value: Value, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldLiteral<Value, Occurrence>> {
    _NativeFieldValue(value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldAdd<Occurrence: _NativeFieldBinarySite>(
    _ left: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ right: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) throws -> _NativeFieldValue<_NativeFieldComputation<Int, Occurrence>>
where Occurrence.Left.Value == Int, Occurrence.Right.Value == Int {
    try _NativeFieldValue(_nativeIntAdd(left.value, right.value))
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
@inlinable public func _nativeFieldInsert<Occurrence: _NativeFieldBinarySite, Element: Hashable & Sendable>(
    _ members: _NativeFieldValue<Occurrence.Left>, from _: Occurrence.Left.Type,
    _ member: _NativeFieldValue<Occurrence.Right>, from _: Occurrence.Right.Type, at _: Occurrence.Type
) -> _NativeFieldValue<_NativeFieldComputation<Set<Element>, Occurrence>>
where Occurrence.Left.Value == Set<Element>, Occurrence.Right.Value == Element {
    var result = members.value
    _nativeSetInsert(&result, member.value)
    return _NativeFieldValue(result)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFieldPredicate<Origin: _NativeFieldOrigin>(
    _ operand: _NativeFieldValue<Origin>, from _: Origin.Type
) -> Bool where Origin.Value == Bool {
    operand.value
}

@_documentation(visibility: internal)
@inlinable public func _nativeWriteField<Position: _NativeWritePosition>(
    _ operand: _NativeFieldValue<Position.Source>, from _: Position.Source.Type,
    at _: _NativeWrite<Position.Field, Position>.Type, in _: borrowing _NativeFieldScope<Position>
) -> _NativeFieldValue<_NativeWrite<Position.Field, Position>> where Position.Source.Value == Position.Field.Value {
    _NativeFieldValue(operand.value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeAdvanceFieldWrites<Position: _NativeWritePosition>(
    _: consuming _NativeFieldScope<Position>, after _: _NativeFieldValue<_NativeWrite<Position.Field, Position>>
) -> _NativeFieldScope<Position.Next> {
    _NativeFieldScope()
}

@_documentation(visibility: internal)
@inlinable public func _nativePublishField<Field: _NativeWritableFieldProjection, Position, Terminal: _NativeTerminalWritePosition>(
    _ operand: _NativeFieldValue<_NativeWrite<Field, Position>>, at _: _NativeWrite<Field, Position>.Type,
    to state: inout Field.Root, in _: borrowing _NativeFieldScope<Terminal>
) {
    Field._assign(operand.value, to: &state)
}

/// The checked integer recorder publishes the already evaluated values in source assignment order.
@_documentation(visibility: internal)
@inlinable public func _nativeFieldFailureInt<Origin: _NativeFieldOrigin>(
    _ operand: _NativeFieldValue<Origin>, from _: Origin.Type
) -> Int where Origin.Value == Int {
    operand.value
}
