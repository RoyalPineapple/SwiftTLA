/// The fields of a model's struct, walked once per model: every stored field with its formal name and how the export
/// writes it, and each setting. The library builds the state's identity, its hash and its export from this one walk,
/// so a model lists its fields once (`_heldFields`), and the struct is the state.
@_documentation(visibility: internal)
public protocol _HeldFields {
    /// The author's struct.
    associatedtype HeldModel
    /// Visits each field of `left`, with the same field of `right` for a visitor that compares two states.
    static func _heldFields<Visitor: _HeldFieldVisitor>(_ left: HeldModel, _ right: HeldModel, into visitor: inout Visitor) throws
}

/// What `_heldFields` visits: a field the export writes, at its formal name, and a setting, which the export leaves out.
@_documentation(visibility: internal)
public protocol _HeldFieldVisitor {
    associatedtype Sink: _NativeProjectionSink
    mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ left: Value, _ right: @autoclosure () throws -> Value,
        _ write: (Value, inout Sink) throws -> Void) throws
    mutating func setting<Value: Hashable>(_ left: Value, _ right: @autoclosure () throws -> Value) throws
}

/// Whether two states hold the same value in every stored field, whatever the author's own `==` says.
@usableFromInline
struct _HeldEquality: _HeldFieldVisitor {
    @usableFromInline var equal = true
    @inlinable init() {}
    @inlinable mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ left: Value, _ right: @autoclosure () throws -> Value,
        _ write: (Value, inout _NativeProjectionCollector) throws -> Void
    ) throws {
        if equal { equal = try left == right() }
    }
    @inlinable mutating func setting<Value: Hashable>(_ left: Value, _ right: @autoclosure () throws -> Value) throws {
        if equal { equal = try left == right() }
    }
}

/// Every stored field, hashed.
@usableFromInline
struct _HeldHashing: _HeldFieldVisitor {
    @usableFromInline var hasher: Hasher
    @inlinable init(_ hasher: Hasher) { self.hasher = hasher }
    @inlinable mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ left: Value, _ right: @autoclosure () throws -> Value,
        _ write: (Value, inout _NativeProjectionCollector) throws -> Void
    ) {
        hasher.combine(left)
    }
    @inlinable mutating func setting<Value: Hashable>(_ left: Value, _ right: @autoclosure () throws -> Value) {
        hasher.combine(left)
    }
}

/// The export of a state: each field the export writes, into a projection sink.
@usableFromInline
struct _HeldExport<Sink: _NativeProjectionSink>: _HeldFieldVisitor {
    @usableFromInline var sink: Sink
    @inlinable init(_ sink: Sink) { self.sink = sink }
    @inlinable mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ left: Value, _ right: @autoclosure () throws -> Value,
        _ write: (Value, inout Sink) throws -> Void
    ) throws {
        try sink.field(token, left, write)
    }
    @inlinable mutating func setting<Value: Hashable>(_ left: Value, _ right: @autoclosure () throws -> Value) {}
}

/// The composer's key for a state: the author's struct itself, told apart by every field it stores.
@_documentation(visibility: internal)
public struct _HeldKey<Fields: _HeldFields>: Hashable {
    public let model: Fields.HeldModel

    @inlinable public init(_ model: Fields.HeldModel) { self.model = model }

    @inlinable public static func == (left: Self, right: Self) -> Bool {
        var equality = _HeldEquality()
        return (try? Fields._heldFields(left.model, right.model, into: &equality)) != nil && equality.equal
    }

    @inlinable public func hash(into hasher: inout Hasher) {
        var hashing = _HeldHashing(hasher)
        try? Fields._heldFields(model, model, into: &hashing)
        hasher = hashing.hasher
    }
}

/// Compare a nested member on its struct. Its own comparison includes any members it holds.
@_documentation(visibility: internal)
public func _sameOwnedTurnState<Member: _LinkedModel>(_ left: Member, _ right: Member) -> Bool {
    left._sameTurnState(as: right)
}

/// A leaf that takes its turns through its held machine has the same typed field walk.
@_documentation(visibility: internal)
@_disfavoredOverload
public func _sameOwnedTurnState<Member: SystemMemberModel>(_ left: Member, _ right: Member) -> Bool
where Member.Machine: _HeldMachine, Member.Machine.HeldModel == Member {
    _HeldKey<Member.Machine>(left) == _HeldKey<Member.Machine>(right)
}

/// The startup guard declines a holder with a member whose process state lives outside its value.
@_documentation(visibility: internal)
@_disfavoredOverload
public func _sameOwnedTurnState<Member: SystemMemberModel>(_: Member, _: Member) -> Bool { false }

/// Compare copies by id, independently of dictionary iteration order.
@_documentation(visibility: internal)
public func _sameOwnedCopies<Member>(
    _ left: [MemberID<Member>: Member], _ right: [MemberID<Member>: Member], by same: (Member, Member) -> Bool
) -> Bool {
    guard left.count == right.count else { return false }
    for (id, value) in left {
        guard let other = right[id], same(value, other) else { return false }
    }
    return true
}

/// The export of the author's struct `model`, read from the struct itself.
@_documentation(visibility: internal)
@inlinable
public func _heldFormal<Fields: _HeldFields>(_: Fields.Type, _ model: Fields.HeldModel) throws -> TLAStateProjection {
    var export = _HeldExport(_NativeProjectionCollector())
    try Fields._heldFields(model, model, into: &export)
    return try export.sink.projection()
}

/// What a model said in its last step, as its state holds it (`_HeldFields`'s outputs field). Here, the `map` is the
/// array's own: in a model's extension the name could also mean the model language's `map`.
@_documentation(visibility: internal)
@inlinable
public func _heldOutputs<Outputs: _OutputBinding>(_ outputs: Outputs) -> [TransitionEffectObservation] {
    outputs._said.map(Outputs._observation)
}
