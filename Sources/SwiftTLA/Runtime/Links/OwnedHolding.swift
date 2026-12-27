/// Runs one step the struct takes in place: its answer, false when a `#when` refused it before any write, nil when the
/// step is not in place.
@_documentation(visibility: internal)
@inlinable
public func _stepInPlace(_ step: () throws -> Bool?) -> Bool? {
    do {
        return try step()
    } catch let error {
        if _isRefusal(error) {
            RefusalReasons.noteIfCollecting(error)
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

/// A child with links or without the generated value protocol lists its turns at the value.
@_documentation(visibility: internal)
public func _appendOwnedTurns<Member: SystemMemberModel>(_: Member.Type, box _: Int, to _: inout [_OwnedTurn]) -> Bool { false }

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
) throws(E) where Member._Turn == _BoundTurn<Member.Machine.Action>, Member.Machine: _HeldMachine {
    let base = number
    try model._turns { (turn: Member._Turn) throws(E) in
        try visit(turn.owned(number: base, box: box, copy: copy?.number))
    }
    number += Member.Machine._heldTurns.count
}

/// Only members that still have links reserve delivery slots for their other actors.
/// Carry their typed turn as a member turn so sends still reach those links.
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
    number += Member.Machine._systemInsideStepCount
}

/// A child outside the generated model protocol, such as a leaf with a procedure.
/// Its plain machine declares its process count as a literal.
@_documentation(visibility: internal)
public func _visitOwnedTurns<Member: SystemMemberModel, E: Error>(
    _: Member, box: Int, copy: MemberID<Member>?, number: inout Int,
    _ visit: (_OwnedTurn) throws(E) -> Void
) throws(E) {
    let count = Member.Machine._systemInsideStepCount
    for index in 0..<count {
        try visit(_OwnedTurn(number: number + index, box: box, turn: index + 1, copy: copy?.number))
    }
    number += count
}

/// Only the outer value can tell whether a child output survived its handlers.
/// Trial bindings stay private until the complete turn has a visible effect.
@_documentation(visibility: internal)
public func _takeOwnedMove<Root: _LinkedModel>(
    on root: inout Root, includeStutters: Bool, _ take: (inout Root) throws -> Bool
) throws -> Bool {
    if includeStutters { return try take(&root) }
    let sent = _LinkedHolding.sentCount
    let choosing = ChoicePicker.picking != nil && ChoiceScript.current == nil
    return try _pickInPlace(when: choosing) {
        var next = root
        guard try take(&next),
              next._said.count != root._said.count || _LinkedHolding.sentCount != sent || !root._sameTurnState(as: next) else {
            if choosing { throw Refusal(reason: "The owned turn cannot move.") }
            return false
        }
        root = next
        return true
    }
}

/// A leaf takes its own numbered turn. Pass through the member's accessor so its
/// ordered outputs reach the holder before control returns to the caller.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Member: _LinkedModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool = false) throws -> Bool
where Member._Turn == Int {
    try model._take(turn.turn, includeStutters: includeStutters)
}

/// An owned holder takes the child turn it listed, including the copy identity.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Member: _LinkedModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool = false) throws -> Bool
where Member._Turn == _OwnedTurn {
    guard let inner = turn.inner.first else { return false }
    return try model._take(inner, includeStutters: includeStutters)
}

/// A member with links lists its own typed turn in the descriptor.
@_documentation(visibility: internal)
@inlinable
public func _takeOwnedTurn<Member: _LinkedModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool = false) throws -> Bool {
    guard let member = turn.member else { return false }
    return try _memberTake(member, on: &model, includeStutters: includeStutters)
}

/// A holder can run on its value only when every child keeps its control state.
/// A plain leaf can supply a held body even when its async helper declaration
/// prevents it from conforming to the generated protocol.
@_documentation(visibility: internal)
public func _holdsOwnedTurnState<Member: _LinkedModel>(_: Member.Type) -> Bool { Member._holdsTurnState }

@_documentation(visibility: internal)
@_disfavoredOverload
public func _holdsOwnedTurnState<Member: SystemMemberModel>(_: Member.Type) -> Bool
where Member.Machine: _HeldMachine, Member.Machine.HeldModel == Member { true }

@_documentation(visibility: internal)
@_disfavoredOverload
public func _holdsOwnedTurnState<Member: SystemMemberModel>(_: Member.Type) -> Bool { false }

/// A held leaf can take a numbered turn even when its authored fast path has no case.
@_documentation(visibility: internal)
@_disfavoredOverload
public func _takeOwnedTurn<Member: SystemMemberModel>(_ turn: _OwnedTurn, on model: inout Member, includeStutters: Bool = false) throws -> Bool
where Member.Machine: _HeldMachine, Member.Machine.HeldModel == Member, Member.Machine.HeldTurn == Int {
    try Member.Machine._heldTake(turn.turn, on: &model, includeStutters: includeStutters)
}

/// The run declines the entire value path before entering a holder with hidden frames.
@_documentation(visibility: internal)
@_disfavoredOverload
public func _takeOwnedTurn<Member: SystemMemberModel>(_: _OwnedTurn, on _: inout Member, includeStutters _: Bool = false) throws -> Bool {
    throw SystemMachineError.memberMismatch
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

/// The count of a step that says more than any mailbox holds: no bound is known.
public let _unboundedSaid = Int(Int32.max)

/// The most one call of the action written `action` says to the holder of the owned member `Member`
/// (`_LinkedModel._mostSaid(byAction:)`): unbounded for a member that does not count it.
@_documentation(visibility: internal)
public func _ownedSaid<Member>(by _: Member.Type, action: String) -> Int {
    (Member.self as? any _LinkedModel.Type)?._mostSaid(byAction: action) ?? _unboundedSaid
}

/// The most the turn `turn` of an owned member `Member` says to its holder: the member's own count of its turn
/// (`_LinkedModel._sends(_:)`), unbounded for a member that is no `_LinkedModel`.
@_documentation(visibility: internal)
public func _ownedTurnSaid<Member: _LinkedModel>(_: Member.Type, _ turn: _OwnedTurn) -> Int where Member._Turn == Int {
    Member._sends(turn.turn)[0]
}

@_documentation(visibility: internal)
public func _ownedTurnSaid<Member: _LinkedModel>(_: Member.Type, _ turn: _OwnedTurn) -> Int where Member._Turn == _OwnedTurn {
    guard let inner = turn.inner.first else { return _unboundedSaid }
    return Member._sends(inner)[0]
}

@_documentation(visibility: internal)
public func _ownedTurnSaid<Member: _LinkedModel>(_: Member.Type, _ turn: _OwnedTurn) -> Int {
    guard let member = turn.member else { return _unboundedSaid }
    return _memberSends(member, of: Member.self)[0]
}

@_documentation(visibility: internal)
public func _ownedTurnSaid<Member>(_: Member.Type, _: _OwnedTurn) -> Int { _unboundedSaid }

/// Counts added, no count past unbounded.
@_documentation(visibility: internal)
public func _saidSum(_ counts: Int...) -> Int { Swift.min(counts.reduce(0) { Swift.min($0 + $1, _unboundedSaid) }, _unboundedSaid) }

/// The largest of counts.
@_documentation(visibility: internal)
public func _saidLargest(_ counts: Int...) -> Int { counts.max() ?? 0 }

/// Counts multiplied, no count past unbounded.
@_documentation(visibility: internal)
public func _saidTimes(_ left: Int, _ right: Int) -> Int {
    let (product, overflow) = left.multipliedReportingOverflow(by: right)
    return overflow ? _unboundedSaid : Swift.min(product, _unboundedSaid)
}

/// A system member's machine that takes its turns on the author's struct (`SwiftEmitter.heldSource`): the own part's
/// machine of a model with owned members takes its process's turns through it.
@_documentation(visibility: internal)
public protocol _HeldMachine: _HeldFields {
    static func _heldMachine(_ model: HeldModel) -> Self
    /// A site can be bound to several members of a process family.
    static var _heldTurns: [Int] { get }
    /// Takes inside step `turn` on `model` in place. False, with `model` unchanged, when the step is not enabled or a
    /// `#when` refuses.
    associatedtype HeldTurn = Int
    static func _heldTake(_ turn: HeldTurn, on model: inout HeldModel, includeStutters: Bool) throws -> Bool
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
    guard let member = turn.member else { return String(turn.turn) }
    return _memberTurnName(member, of: Member.self)
}

/// A member whose turns the holder lists by number alone.
@_documentation(visibility: internal)
@_disfavoredOverload
@inlinable
public func _ownedTurnName<Member>(_: Member.Type, _ turn: _OwnedTurn) -> String {
    turn.inner.first.map { "\($0.box).\($0.turn)" } ?? String(turn.turn)
}
