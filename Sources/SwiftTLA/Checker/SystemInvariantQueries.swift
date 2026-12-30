// Leaves are already the authored value. Only a holder needs to build
// a projection to hide linked roles and preserve the owned copy IDs.
extension ModelDefinition {
    @_documentation(visibility: internal)
    public typealias _OwnedState = Self
    @_documentation(visibility: internal)
    public static func _ownedState(_ model: Self) -> Self { model }
    @_documentation(visibility: internal)
    public static func _ownedModel(_ model: Self) -> Self { model }
}

/// The typed, public part of a composed snapshot. Implementations omit linked
/// members and use each owned child's projection, preserving copy identifiers.
@_documentation(visibility: internal)
public protocol _OwnedSystemProjection: SystemSpecification {
    associatedtype _OwnedState
    static func _ownedState(_ model: Model) -> _OwnedState
}

/// Only a closed set of owned roles can reconstruct this owner from public state.
@_documentation(visibility: internal)
public protocol _OwnedSystemLoading: _OwnedSystemProjection {
    static func _ownedModel(_ state: _OwnedState) -> Model
}

/// The selector maps only this owner's authored invariants to checker properties.
@_documentation(visibility: internal)
public protocol _SystemInvariantQueries: SystemSpecification {
    associatedtype _Invariant
    static func _property(_ invariant: _Invariant) -> Property
}

/// A nonempty set of obligations with no linked private observations.
@_documentation(visibility: internal)
public protocol _SystemInvariantAggregate: SystemSpecification {}

extension SystemSnapshot where Spec: _OwnedSystemProjection {
    @_documentation(visibility: internal)
    public typealias _OwnedState = Spec._OwnedState

    @_documentation(visibility: internal)
    public static func _ownedState(_ model: Spec.Model) -> _OwnedState { Spec._ownedState(model) }

    @_documentation(visibility: internal)
    public static func _ownedState(_ machine: Self) throws -> Spec._OwnedState { try machine.ownedState }

    /// The parent's own fields and recursively owned state at this instant.
    public var ownedState: Spec._OwnedState {
        get throws { try Spec._ownedState(_systemModelForStep()) }
    }
}

extension SystemSnapshot where Spec: _OwnedSystemLoading {
    @_documentation(visibility: internal)
    public static func _ownedModel(_ state: Spec._OwnedState) -> Spec.Model { Spec._ownedModel(state) }
}

extension SystemSnapshot where Spec: _SystemInvariantQueries {
    /// Evaluate only the selected invariant at the current, settled snapshot.
    public func satisfies(_ invariant: Spec._Invariant) throws -> Bool {
        try violatedInvariants(checking: [Spec._property(invariant)], atLevel: 1).isEmpty
    }
}

extension SystemSnapshot where Spec: _SystemInvariantAggregate {
    /// Evaluate the parent and every owned role in the checker's normal order.
    public var satisfiesAll: Bool {
        get throws { try violatedInvariants(checking: Set(Self.invariantProperties), atLevel: 1).isEmpty }
    }
}
