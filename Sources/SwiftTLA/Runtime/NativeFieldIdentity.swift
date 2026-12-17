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
    static func _modify(_ state: inout Root, _ mutate: (inout Value) -> Void)
}

/// The declaration or expression occurrence that produced an operand.
@_documentation(visibility: internal)
public protocol _NativeFieldOrigin {
    associatedtype Value: Sendable
}

/// The declaration of a public action argument selected by dispatch.
@_documentation(visibility: internal)
public protocol _NativeActionArgument: _NativeFieldOrigin {}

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

/// An evaluated mutation whose only consumer is terminal publication to its collection field.
@_documentation(visibility: internal)
public struct _NativePendingCollectionMutation<Position: _NativeCollectionWritePosition>: Sendable {
    @usableFromInline let member: Position.Source.Value

    @usableFromInline
    init(_ member: Position.Source.Value) { self.member = member }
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

/// The independently selected input declaration for a unary operation.
@_documentation(visibility: internal)
public protocol _NativeFieldUnarySite {
    associatedtype Operand: _NativeFieldOrigin
}

/// The selected condition for one authored guard.
@_documentation(visibility: internal)
public protocol _NativeFieldPredicateSite {
    associatedtype Condition: _NativeFieldOrigin where Condition.Value == Bool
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
public protocol _NativeCollectionWritePosition: _NativeWritePosition {
    associatedtype Mutation: _NativeFieldCollectionMutation where Mutation.Element == Source.Value, Mutation.Collection == Field.Value
}

@_documentation(visibility: internal)
public protocol _NativeStartCollectionWritePosition: _NativeStartWritePosition, _NativeCollectionWritePosition {}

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
@inlinable public func _nativeCaptureActionArgument<Argument: _NativeActionArgument>(
    _ value: Argument.Value, at _: Argument.Type
) -> _NativeFieldValue<Argument> {
    _NativeFieldValue(value)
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
@inlinable public func _nativeFieldPredicate<Occurrence: _NativeFieldPredicateSite>(
    _ operand: _NativeFieldValue<Occurrence.Condition>, from _: Occurrence.Condition.Type, at _: Occurrence.Type
) -> Bool {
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
@inlinable public func _nativeStageFieldMutation<Position: _NativeCollectionWritePosition>(
    _ member: _NativeFieldValue<Position.Source>, from _: Position.Source.Type,
    at _: _NativeWrite<Position.Field, Position>.Type, in _: borrowing _NativeFieldScope<Position>
) -> _NativePendingCollectionMutation<Position> {
    _NativePendingCollectionMutation(member.value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeAdvanceFieldWrites<Position: _NativeCollectionWritePosition>(
    _: consuming _NativeFieldScope<Position>, after _: _NativePendingCollectionMutation<Position>
) -> _NativeFieldScope<Position.Next> {
    _NativeFieldScope()
}

@_documentation(visibility: internal)
@inlinable public func _nativePublishFieldMutation<Position: _NativeCollectionWritePosition, Terminal: _NativeTerminalWritePosition>(
    _ mutation: _NativePendingCollectionMutation<Position>, at _: _NativeWrite<Position.Field, Position>.Type,
    to state: inout Position.Field.Root, in _: borrowing _NativeFieldScope<Terminal>
) {
    Position.Field._modify(&state) { Position.Mutation._apply(mutation.member, to: &$0) }
}

@_documentation(visibility: internal)
@inlinable public func _nativePublishField<Field: _NativeWritableFieldProjection, Position, Terminal: _NativeTerminalWritePosition>(
    _ operand: _NativeFieldValue<_NativeWrite<Field, Position>>, at _: _NativeWrite<Field, Position>.Type,
    to state: inout Field.Root, in _: borrowing _NativeFieldScope<Terminal>
) {
    Field._assign(operand.value, to: &state)
}

/// Use the library conformance for the enrolled scalars and collections.
/// An unrepresentable member must not silently shorten the observed history.
@_documentation(visibility: internal)
public func _nativeFieldHistoryValue<Origin: _NativeFieldOrigin>(
    _ operand: _NativeFieldValue<Origin>, from _: Origin.Type
) throws -> TLAValue where Origin.Value: TLAValueConvertible {
    guard operand.value.sourceIssue == nil else {
        throw TLAStateProjectionDiagnostic.invalidValue(path: "reached write")
    }
    return operand.value.tlaValue
}

/// This copy is created only inside the observer's autoclosure. Publication
/// still owns the sole mutation of application state.
@_documentation(visibility: internal)
public func _nativeFieldHistoryValue<Position: _NativeCollectionWritePosition>(
    _ mutation: _NativePendingCollectionMutation<Position>, from origin: _NativeWrite<Position.Field, Position>.Type,
    state: Position.Field.Root
) throws -> TLAValue where Position.Field.Value: TLAValueConvertible {
    var value = Position.Field._project(state)
    Position.Mutation._apply(mutation.member, to: &value)
    return try _nativeFieldHistoryValue(.init(value), from: origin)
}
