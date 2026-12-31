/// The fields of a model's struct, walked once per model: every stored field with its formal name and how the export
/// writes it, and each setting. The library builds the state's identity, its hash and its export from this one walk,
/// so a model lists its fields once (`_heldFields`), and the struct is the state.
@_documentation(visibility: internal)
public protocol _HeldFields: Sendable, _MemberSender {
    /// Declare each read once. Only equality needs two values, and it stops reading at the first mismatch.
    static func _heldFields<Visitor: _HeldFieldVisitor<Self>>(into visitor: inout Visitor) throws(Visitor.Failure)
}

/// What `_heldFields` visits: a field the export writes, at its formal name, and a setting, which the export leaves out.
@_documentation(visibility: internal)
public protocol _HeldFieldVisitor<Root> {
    associatedtype Root
    associatedtype Sink: _NativeProjectionSink
    /// Only exporting a field can fail. The structural reads themselves are total.
    associatedtype Failure: Error
    var finished: Bool { get }
    /// An execution snapshot records what arrived on its edge. A held value
    /// instead owns the emissions still waiting to be collected.
    var arrivals: [TransitionEffectObservation]? { get }
    mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ read: (Root) -> Value,
        _ write: (Value, inout Sink) throws -> Void) throws(Failure)
    mutating func setting<Value: Hashable>(_ read: (Root) -> Value)
}

extension _HeldFieldVisitor {
    public var finished: Bool { false }
    public var arrivals: [TransitionEffectObservation]? { nil }
}

/// Whether two states hold the same value in every stored field, whatever the author's own `==` says.
@usableFromInline
struct _HeldEquality<Root>: _HeldFieldVisitor {
    @usableFromInline typealias Failure = Never
    @usableFromInline let left: Root
    @usableFromInline let right: Root
    @usableFromInline var equal = true
    @inlinable var finished: Bool { !equal }
    @inlinable init(_ left: Root, _ right: Root) { self.left = left; self.right = right }
    @inlinable mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ read: (Root) -> Value,
        _ write: (Value, inout _NativeProjectionCollector) throws -> Void
    ) {
        setting(read)
    }
    @inlinable mutating func setting<Value: Hashable>(_ read: (Root) -> Value) {
        if equal { equal = read(left) == read(right) }
    }
}

/// Every stored field, hashed.
@usableFromInline
struct _HeldHashing<Root>: _HeldFieldVisitor {
    @usableFromInline typealias Failure = Never
    @usableFromInline let model: Root
    @usableFromInline var hasher: Hasher
    @inlinable init(_ model: Root, _ hasher: Hasher) { self.model = model; self.hasher = hasher }
    @inlinable mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ read: (Root) -> Value,
        _ write: (Value, inout _NativeProjectionCollector) throws -> Void
    ) {
        setting(read)
    }
    @inlinable mutating func setting<Value: Hashable>(_ read: (Root) -> Value) {
        hasher.combine(read(model))
    }
}

/// The export of a state: each field the export writes, into a projection sink.
@usableFromInline
struct _HeldExport<Root, Sink: _NativeProjectionSink>: _HeldFieldVisitor {
    @usableFromInline typealias Failure = any Error
    @usableFromInline let model: Root
    @usableFromInline var sink: Sink
    @usableFromInline let arrivals: [TransitionEffectObservation]?
    @inlinable mutating func field<Value: Hashable>(
        _ token: TLAStateProjection.Token, _ read: (Root) -> Value,
        _ write: (Value, inout Sink) throws -> Void
    ) throws {
        try sink.field(token, read(model), write)
    }
    @inlinable mutating func setting<Value: Hashable>(_ read: (Root) -> Value) {}
}

/// State identity compares every stored field of the authored model.
@_documentation(visibility: internal)
public struct _HeldKey<Fields: _HeldFields>: Hashable, Sendable {
    public let model: Fields

    @inlinable public init(_ model: Fields) { self.model = model }

    @inlinable public static func == (left: Self, right: Self) -> Bool {
        var equality = _HeldEquality(left.model, right.model)
        Fields._heldFields(into: &equality)
        return equality.equal
    }

    @inlinable public func hash(into hasher: inout Hasher) {
        var hashing = _HeldHashing(model, hasher)
        Fields._heldFields(into: &hashing)
        hasher = hashing.hasher
    }
}

/// A nested value keeps its own typed identity, including any children it owns.
@_documentation(visibility: internal)
public func _ownedIdentity<Member: _HeldFields>(_ member: Member) -> _HeldKey<Member> {
    _HeldKey(member)
}

/// Keep the copy dictionary intact during the turn-state comparison. Each
/// member's key is made only when the comparison reaches its id.
@_documentation(visibility: internal)
public struct _OwnedCopyKeys<Fields: _HeldFields>: Hashable {
    let copies: [MemberID<Fields>: Fields]

    public static func == (left: Self, right: Self) -> Bool {
        guard left.copies.count == right.copies.count else { return false }
        for (id, value) in left.copies {
            guard let other = right.copies[id], _HeldKey<Fields>(value) == _HeldKey<Fields>(other) else { return false }
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        // Dictionary order can differ. Combine each id with its own member
        // before folding the entries in an order-independent way.
        var entries = 0
        for (id, value) in copies {
            var entry = hasher
            entry.combine(id)
            entry.combine(_HeldKey<Fields>(value))
            entries ^= entry.finalize()
        }
        hasher.combine(copies.count)
        hasher.combine(entries)
    }
}

@_documentation(visibility: internal)
public func _ownedIdentity<Member: _HeldFields>(_ copies: [MemberID<Member>: Member]) -> _OwnedCopyKeys<Member> {
    _OwnedCopyKeys(copies: copies)
}

/// Project the same ordered fields that establish model identity. Only the
/// snapshot's arriving outputs differ from the held model's pending emissions.
@_documentation(visibility: internal)
public func _visitHeldProjection<Fields: _HeldFields, Sink: _NativeProjectionSink>(
    _ model: Fields, into sink: inout Sink, arrivals: [TransitionEffectObservation]? = nil
) throws {
    var export = _HeldExport(model: model, sink: consume sink, arrivals: arrivals)
    defer { sink = export.sink }
    try Fields._heldFields(into: &export)
}

/// The export of the author's struct `model`, read from the struct itself.
@_documentation(visibility: internal)
public func _heldFormal<Fields: _HeldFields>(_: Fields.Type, _ model: Fields,
                                             omittingHolderOutputs: Bool = false) throws -> TLAStateProjection {
    var sink = _NativeProjectionCollector(omittingHolderOutputs: omittingHolderOutputs)
    try _visitHeldProjection(model, into: &sink)
    return try sink.projection()
}

/// What a model said in its last step, as its state holds it (`_HeldFields`'s outputs field). Here, the `map` is the
/// array's own: in a model's extension the name could also mean the model language's `map`.
@_documentation(visibility: internal)
@inlinable
public func _heldOutputs<Outputs: _OutputBinding>(_ outputs: Outputs) -> [TransitionEffectObservation] {
    outputs._said.map(Outputs._observation)
}
