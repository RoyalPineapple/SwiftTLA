/// What a claim the author marks on a model says, as the checker judges it over a composition.
@_documentation(visibility: internal)
public enum _LinkedClaimKind: Hashable, Sendable {
    /// `@Invariant`: holds in every state.
    case invariant
    /// `@Reachable`: holds in some state.
    case reachable
    /// `@Eventually`, `@AlwaysEventually`, `@EventuallyAlways`: holds eventually, infinitely often, or from some state on.
    case eventually, alwaysEventually, eventuallyAlways
    /// `@LeadsTo(from:)`: once `from` holds, the claim holds then or later.
    case leadsTo
    /// `@Assumption`: holds of the start, before anything runs.
    case assumption
    /// `@Constraint`: the states the check explores.
    case constraint
    /// `@ActionConstraint`: the steps the check explores.
    case actionConstraint
}

/// One claim the author marks on a model, read from the model's own value: the `Bool` property or method the author
/// wrote. The macro writes the model's list (`_LinkedComposable._linkedClaims`), in declaration order.
@_documentation(visibility: internal)
public struct _LinkedClaim<Model> {
    /// The property's or method's name.
    public let name: String
    public let kind: _LinkedClaimKind
    /// The claim's `Bool` on a value; for `@LeadsTo`, where it leads to.
    let holds: (Model) -> Bool
    /// `@LeadsTo(from:)`: the `Bool` it starts from.
    let from: ((Model) -> Bool)?
    /// `@ActionConstraint`: whether the step from the first value to the second is explored.
    let allows: ((Model, Model) -> Bool)?

    /// A claim on one value: every kind but `@LeadsTo` and `@ActionConstraint`.
    public init(_ name: String, _ kind: _LinkedClaimKind, holds: @escaping (Model) -> Bool) {
        precondition(kind != .leadsTo && kind != .actionConstraint, "A claim on one value.")
        self.name = name
        self.kind = kind
        self.holds = holds
        from = nil
        allows = nil
    }

    /// `@LeadsTo(from:)`.
    public init(leadsTo name: String, from: @escaping (Model) -> Bool, to holds: @escaping (Model) -> Bool) {
        self.name = name
        kind = .leadsTo
        self.holds = holds
        self.from = from
        allows = nil
    }

    /// `@ActionConstraint`: `self` is the value before the step, `next` the one after.
    public init(actionConstraint name: String, allows: @escaping (Model, Model) -> Bool) {
        self.name = name
        kind = .actionConstraint
        holds = { _ in true }
        from = nil
        self.allows = allows
    }
}

extension _LinkedComposable {
    /// A model that marks no claim. The macro writes the list on every model it makes `_LinkedComposable`.
    public static var _linkedClaims: [_LinkedClaim<Self>] { [] }
    /// A model without a process is always finished. The macro writes it on every model it makes `_LinkedComposable`.
    public var _finished: Bool { true }
}

extension _LinkedClaim {
    /// The claim of a member the holder stores, read through the holder's value: named `member.claim`.
    func through<Holder>(_ member: KeyPath<Holder, Model>, named role: String) -> _LinkedClaim<Holder> {
        let holds = holds, from = from, allows = allows
        return _LinkedClaim<Holder>(
            name: role + "." + name, kind: kind, holds: { holds($0[keyPath: member]) },
            from: from.map { from in { from($0[keyPath: member]) } },
            allows: allows.map { allows in { allows($0[keyPath: member], $1[keyPath: member]) } })
    }

    private init(name: String, kind: _LinkedClaimKind, holds: @escaping (Model) -> Bool, from: ((Model) -> Bool)?,
                 allows: ((Model, Model) -> Bool)?) {
        self.name = name
        self.kind = kind
        self.holds = holds
        self.from = from
        self.allows = allows
    }
}

/// The claims of an `@Owned` member, which its holder stores: each named `member.claim` and read through the
/// holder's value. The macro writes a call for each owned member of a holder (`_linkedClaims`).
@_documentation(visibility: internal)
public func _ownedMemberClaims<Holder, Member: _LinkedComposable>(_ member: KeyPath<Holder, Member>, named role: String)
    -> [_LinkedClaim<Holder>] {
    Member._linkedClaims.map { $0.through(member, named: role) }
}

/// A member the composer can't read yet (it takes no input, so it is not a `_LinkedModel`) answers no claim.
@_documentation(visibility: internal)
public func _ownedMemberClaims<Holder, Member>(_ member: KeyPath<Holder, Member>, named role: String)
    -> [_LinkedClaim<Holder>] { [] }

/// Whether every process of an `@Owned` member has finished.
@_documentation(visibility: internal)
public func _ownedMemberFinished<Member: _LinkedComposable>(_ member: Member) -> Bool { member._finished }

/// A member the composer can't read yet has no process the composer knows of.
@_documentation(visibility: internal)
public func _ownedMemberFinished<Member>(_ member: Member) -> Bool { true }

/// A claim of one member, over the values the composer stores.
struct LinkedMemberClaim {
    let name: String
    let kind: _LinkedClaimKind
    let holds: (AnyHashable) -> Bool
    let from: ((AnyHashable) -> Bool)?
    let allows: ((AnyHashable, AnyHashable) -> Bool)?

    init<Model>(_ claim: _LinkedClaim<Model>, value: @escaping (AnyHashable) -> Model) {
        name = claim.name
        kind = claim.kind
        holds = { claim.holds(value($0)) }
        from = claim.from.map { from in { from(value($0)) } }
        allows = claim.allows.map { allows in { allows(value($0), value($1)) } }
    }
}

/// A claim of the composed system: one member's claim, named by where the member sits.
struct LinkedSystemClaim {
    /// The top model's type, the roles down to the member, and the claim: `Holder.lamp.neverLit`.
    let name: String
    let member: Int
    let claim: LinkedMemberClaim
    var kind: _LinkedClaimKind { claim.kind }
}

extension LinkedComposition {
    /// Every claim of every member, the top model's first, each member's in declaration order.
    var claims: [LinkedSystemClaim] {
        members.indices.flatMap { member in
            members[member].claims.map { claim in
                LinkedSystemClaim(name: ([members[0].typeName] + roles(of: member) + [claim.name]).joined(separator: "."),
                                  member: member, claim: claim)
            }
        }
    }

    /// The member's roles from the top model down, owned members it sits in included.
    private func roles(of member: Int) -> [String] {
        guard let holder = members[member].holder, let role = members[member].role else { return [] }
        return roles(of: holder) + members[member].within + [role]
    }

    /// The claim's `Bool` in `state`; for `@LeadsTo`, where it leads to.
    func holds(_ claim: LinkedSystemClaim, in state: LinkedState) -> Bool { claim.claim.holds(state.values[claim.member]) }

    /// `@LeadsTo(from:)`: the `Bool` it starts from, in `state`.
    func from(_ claim: LinkedSystemClaim, in state: LinkedState) -> Bool? { claim.claim.from?(state.values[claim.member]) }

    /// Whether the step from `before` to `after` keeps every `@ActionConstraint` of every member.
    func allows(from before: LinkedState, to after: LinkedState) -> Bool {
        claims.allSatisfy { claim in
            claim.claim.allows.map { $0(before.values[claim.member], after.values[claim.member]) } ?? true
        }
    }

    /// Whether every process of every member has finished.
    func finished(_ state: LinkedState) -> Bool {
        members.indices.allSatisfy { members[$0].finished(state.values[$0]) }
    }
}
