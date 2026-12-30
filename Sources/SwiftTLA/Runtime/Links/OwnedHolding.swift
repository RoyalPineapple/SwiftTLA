/// Runs one step the struct takes in place: its answer, false when a `#when` refused it before any write, nil when the
/// step is not in place.
@_documentation(visibility: internal)
@inlinable
public func _stepInPlace(choices: ChoiceScript? = nil, _ step: () throws -> Bool?) -> Bool? {
    do {
        return try step()
    } catch let error {
        if _isRefusal(error) {
            if let reasons = choices?.refusals, let refusal = error as? Refusal { reasons.record(refusal.reason) }
            return false
        }
        _failInPlaceStep(error)
    }
}

/// Whether `error` is a refusal. It compares the error's type rather than casting it: a refused step is the common
/// case of a run that tries every turn, and a dynamic cast costs more than the step's own work.
@inlinable
func _isRefusal(_ error: any Error) -> Bool { type(of: error) == Refusal.self }

/// A step the struct took in place threw an error that is not a refusal: an author's `throw`, or a failed `@Outputs`
/// method. `_LinkedModel`'s steps cannot throw yet, and the struct may be half written, so the run stops here.
@_documentation(visibility: internal)
public func _failInPlaceStep(_ error: any Error) -> Never {
    preconditionFailure("A step of the model failed: \(error)")
}

/// One turn of a model that holds owned members (`_LinkedModel._Turn`): its number, as the system machine numbers its
/// inside steps in the state it was listed in, and the member box and member turn that take it, so the step finds its
/// member without a lookup. In a dictionary of copies, `copy` is the number of the copy's id; a member whose turns
/// change from state to state (it holds copies) names its own turn in `inner`. A turn is the same value in every state
/// that has it: `number` moves when a copy comes or goes, so it is no part of the turn's identity.
public struct _OwnedTurn: Hashable, Sendable, CustomStringConvertible {
    public let number: Int
    public let box: Int
    public let turn: Int
    public let copy: Int?
    public let inner: [_OwnedTurn]
    /// Only admission depends on the queued operation. The site and its
    /// fairness identity are unchanged when the next request arrives.
    @_documentation(visibility: internal)
    public internal(set) var _receiving: Int?
    /// The member's own turn, for a member that lists its turns through the one model protocol (a holder of links):
    /// it takes the turn itself, so the turn reaches its linked members as messages.
    public let member: _MemberTurn?

    @inlinable
    public init(number: Int, box: Int, turn: Int, copy: Int? = nil, inner: [_OwnedTurn] = [], member: _MemberTurn? = nil) {
        self.number = number
        self.box = box
        self.turn = turn
        self.copy = copy
        self.inner = inner
        self.member = member
    }

    /// Nested holders carry their descriptor in inner. A generic role whose
    /// turn type is known only at binding can carry that same value in member.
    /// A leaf reads its own site and family binding directly from this descriptor.
    @_documentation(visibility: internal)
    public var _memberSite: _OwnedTurn {
        inner.first ?? (member?.turn as? _OwnedTurn) ?? self
    }

    /// The ordinal changes when a preceding copy goes away. A child descriptor already
    /// identifies its site, including every copy along the path.
    private var site: Int? { inner.isEmpty && member == nil ? turn : nil }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.box == rhs.box && lhs.site == rhs.site && lhs.copy == rhs.copy && lhs.inner == rhs.inner && lhs.member == rhs.member
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(box)
        hasher.combine(site)
        hasher.combine(copy)
        hasher.combine(inner)
    }

    public func name(_ role: String, _ own: String) -> String {
        role + "_" + own + (copy.map { "(\($0))" } ?? "")
    }

    public var description: String { String(number) }
}

/// Append a member's fixed process sites in declaration order. The holder caches
/// the result only when every member has a fixed list and none is a dictionary.
@_documentation(visibility: internal)
public func _appendOwnedTurns<Member: _LinkedComposable & SystemMemberModel>(
    _: Member.Type, box: Int, to list: inout [_OwnedTurn]
) -> Bool where Member._Turn == Int {
    guard let turns = Member._fixedTurns else { return false }
    for turn in turns { list.append(_OwnedTurn(number: list.count + 1, box: box, turn: turn)) }
    return true
}

/// Keep the child's descriptor, even when both lists are fixed. Its box and site
/// are what its fairness, name, send count and dispatch read.
@_documentation(visibility: internal)
public func _appendOwnedTurns<Member: _LinkedComposable & SystemMemberModel>(
    _: Member.Type, box: Int, to list: inout [_OwnedTurn]
) -> Bool where Member._Turn == _OwnedTurn {
    guard let turns = Member._fixedTurns else { return false }
    for turn in turns {
        list.append(_OwnedTurn(number: list.count + 1, box: box, turn: turn.number, inner: [turn]))
    }
    return true
}

/// A child with bound turns lists its sites on the concrete value.
@_documentation(visibility: internal)
public func _appendOwnedTurns<Member: _LinkedComposable & SystemMemberModel>(_: Member.Type, box _: Int, to _: inout [_OwnedTurn]) -> Bool { false }

/// A leaf in a changing holder, including a dictionary of copies.
@_documentation(visibility: internal)
@inlinable
public func _visitOwnedTurns<Member: _LinkedModel & SystemMemberModel, E: Error>(
    _ model: Member, box: Int, copy: MemberID<Member>?, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) where Member._Turn == Int {
    try model._turns { (turn: Member._Turn) throws(E) in
        try visit(_OwnedTurn(number: number, box: box, turn: turn, copy: copy?.number))
        number += 1
    }
}

/// A nested holder, with the exact path to its child at this value.
@_documentation(visibility: internal)
@inlinable
public func _visitOwnedTurns<Member: _LinkedModel & SystemMemberModel, E: Error>(
    _ model: Member, box: Int, copy: MemberID<Member>?, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) where Member._Turn == _OwnedTurn {
    let base = number
    number += try model._turnSites { (turn: Member._Turn) throws(E) in
        try visit(_OwnedTurn(number: base + turn.number - 1, box: box, turn: turn.number, copy: copy?.number, inner: [turn]))
    }
}

/// Several family instances can be ready at one site. Preserve that site for
/// scheduling and keep the concrete binding in its original action type.
@_documentation(visibility: internal)
public struct _BoundTurn<Action: Hashable & Sendable>: Hashable, Sendable {
    public let site: Int
    public let action: Action

    public init(site: Int, action: Action) {
        self.site = site
        self.action = action
    }

    public func owned(number: Int, box: Int, copy: Int? = nil) -> _OwnedTurn {
        _OwnedTurn(number: number + site - 1, box: box, turn: site, copy: copy, member: _MemberTurn(self))
    }
}

@_documentation(visibility: internal)
public func _boundAction<Action: Hashable & Sendable>(_ turn: _OwnedTurn, as _: Action.Type) -> Action {
    guard let bound = turn.member?.turn as? _BoundTurn<Action> else {
        preconditionFailure("An owned turn must carry its own process binding.")
    }
    return bound.action
}

@_documentation(visibility: internal)
public func _visitOwnedTurns<Member: _LinkedModel & SystemMemberModel, E: Error>(
    _ model: Member, box: Int, copy: MemberID<Member>?, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) where Member._Turn == _BoundTurn<_CheckedSubject<Member>.Action> {
    let base = number
    try model._turns { (turn: Member._Turn) throws(E) in
        try visit(turn.owned(number: base, box: box, copy: copy?.number))
    }
    number += _CheckedSubject<Member>._systemInsideStepCount
}

/// Carry the member’s typed binding when its turn is neither a site nor a nested holder.
@_documentation(visibility: internal)
public func _visitOwnedTurns<Member: _LinkedModel & SystemMemberModel, E: Error>(
    _ model: Member, box: Int, copy: MemberID<Member>?, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) {
    var offset = 0
    try model._turns { (turn: Member._Turn) throws(E) in
        try visit(_OwnedTurn(number: number + offset, box: box, turn: offset + 1, copy: copy?.number, member: _MemberTurn(turn)))
        offset += 1
    }
    number += _CheckedSubject<Member>._systemInsideStepCount
}

/// Only the outer value can tell whether a child output survived its handlers.
/// Trial bindings stay private until the complete turn has a visible effect.
@_documentation(visibility: internal)
public func _takeOwnedMove<Root: _LinkedModel>(
    on root: inout Root, includeStutters: Bool, _ take: (inout Root) throws -> Bool
) throws -> Bool {
    if includeStutters { return try take(&root) }
    let sent = root._swiftTLARequests?.count
    var next = root
    guard try take(&next),
          next._said.count != root._said.count || next._swiftTLARequests?.count != sent || !root._sameTurnState(as: next) else {
        return false
    }
    root = next
    return true
}

/// A leaf takes its own numbered turn. Pass through the member's accessor so its
/// ordered outputs reach the holder before control returns to the caller.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Member: _LinkedModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool,
                                                 choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> Bool
where Member._Turn == Int {
    try model._take(turn.turn, includeStutters: includeStutters, services: nil, choices: choices, assertions: assertions)
}

/// An owned holder takes the child turn it listed, including the copy identity.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Member: _LinkedModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool,
                                                 choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> Bool
where Member._Turn == _OwnedTurn {
    guard let inner = turn.inner.first else { return false }
    return try model._take(inner, includeStutters: includeStutters, services: nil, choices: choices, assertions: assertions)
}

/// A member with links lists its own typed turn in the descriptor.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Member: _LinkedModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool,
                                                 choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> Bool {
    guard let member = turn.member?.turn as? Member._Turn else { return false }
    return try model._take(member, includeStutters: includeStutters, services: nil, choices: choices, assertions: assertions)
}

/// Resolve the copy once. A retired copy cannot take another turn.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedCopyTurn<Member>(_ turn: _OwnedTurn, on copies: inout [MemberID<Member>: Member],
                                       _ take: (inout Member) throws -> Bool) rethrows -> Bool {
    guard let number = turn.copy else { return false }
    let id = MemberID<Member>(number: number)
    guard copies[id] != nil else { return false }
    return try take(&copies[id]!)
}

/// The name the export gives an owned member's turn, without the member's role: the member's own name for it. A
/// single model numbers its turns as the holder's machine does; a holder of owned members names the turn it listed
/// (`_OwnedTurn.inner`).
@_documentation(visibility: internal)
@inlinable
public func _ownedTurnName<Member: _LinkedComposable>(_: Member.Type, _ turn: _OwnedTurn) -> String
where Member._Turn == Int {
    Member._linkedName(turn.turn)
}

@_documentation(visibility: internal)
@inlinable
public func _ownedTurnName<Member: _LinkedComposable>(_: Member.Type, _ turn: _OwnedTurn) -> String
where Member._Turn == _OwnedTurn {
    Member._linkedName(turn.inner.first ?? turn)
}

/// A member that holds links: the holder takes the member's own turn (`_OwnedTurn.member`), named as the member names
/// it.
@_documentation(visibility: internal)
@inlinable
public func _ownedTurnName<Member: _LinkedComposable>(_: Member.Type, _ turn: _OwnedTurn) -> String {
    guard let member = turn.member?.turn as? Member._Turn else { return String(turn.turn) }
    return Member._linkedName(member)
}

/// A process binding that must travel with the owned turn until dispatch.
@_documentation(visibility: internal)
public struct _MemberTurn: Equatable, Sendable, CustomStringConvertible {
    @usableFromInline let turn: any Sendable
    @usableFromInline let same: @Sendable (any Sendable) -> Bool

    @inlinable init<Turn: Equatable & Sendable>(_ turn: Turn) {
        self.turn = turn
        same = { ($0 as? Turn) == turn }
    }

    public var description: String { "\(turn)" }

    public static func == (left: Self, right: Self) -> Bool { left.same(right.turn) }
}
