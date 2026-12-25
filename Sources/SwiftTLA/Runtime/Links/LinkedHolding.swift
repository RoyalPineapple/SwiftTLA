/// A model that holds linked members, as `_LinkedModel` drives it: each step is the author's own method, called on the
/// author's struct in place. What the method sends through a door (`$m.send(...)`) is what the step said on that link;
/// what it says through `outputs` stays in the struct's outbox (`_SaysOutputs`). The macro writes the conformance's
/// members onto the author's struct and calls these.
@_documentation(visibility: internal)
public enum _LinkedHolding {
    /// A turn of the model's own process that cannot run from where the process stands.
    public struct Declined: Error {
        public init() {}
    }

    /// One message a step sent through a door: the link's role, and the member's action it carries.
    public struct Sent: Sendable {
        public let role: String
        let message: TransitionEffectObservation

        /// The copy the message is for, on a copies link (`$ms[id]?.send(...)`), or the copy removed.
        public func copy<Model>(as _: MemberID<Model>.Type) -> MemberID<Model> {
            guard let number = message.copyNumber else { preconditionFailure("A message on '\(role)' names its copy.") }
            return MemberID(number: number)
        }

        /// Whether the message is a copy's removal (`$ms.removeValue(forKey:)`), in its place among the step's sends.
        public var removes: Bool { message.arguments.isEmpty }

        /// Where the answer goes, when the model's process awaits one: nil for a plain send.
        public var address: LinkedReturnAddress? { message.address }

        /// The member's action the message carries.
        public func action<Action>(as _: Action.Type) -> Action {
            guard let action = try? LinkedDoorSend.action(message, as: Action.self) else {
                preconditionFailure("A message sent to '\(role)' carries an action of its member.")
            }
            return action
        }
    }

    /// Inside a step of a holder that owns this model, a message the model sent on a link the holder gives it is the
    /// holder's: it joins the holder's step, as if the holder had sent it. False outside such a step.
    public static func forward(_ sent: Sent) -> Bool {
        guard let log = _AuthoredEffectLog.current else { return false }
        log.append(_AuthoredRequest(requester: 0, output: sent.message))
        return true
    }

    /// Runs `body`, one step written by the author, on `model`: the messages it sent through doors, in order, or nil,
    /// with `model` unchanged, when a `#when` refused it. The step runs on a copy only so that a refusal leaves the
    /// model as it was.
    public static func step<Model>(_ model: inout Model, _ body: (inout Model) throws -> Void) -> [Sent]? {
        var after = model
        let log = _AuthoredEffectLog()
        do {
            try _AuthoredEffectLog.$current.withValue(log) { try body(&after) }
        } catch {
            return nil
        }
        model = after
        return log.takeRequests().compactMap { request in
            guard LinkedDoorSend.isDoorMessage(request.output) else {
                preconditionFailure("A model with links says its outputs in its outbox.")
            }
            return Sent(role: String(request.output.baseName.dropFirst("_send_".count)), message: request.output)
        }
    }
}

/// A turn of a holder's owned member, as the holder lists it among its own (`_LinkedModel._Turn`): the member's own
/// turn, whatever its type. The holder's generated code is the same for every member; the member's own type decides,
/// through the overloads below, whether the one model protocol can drive it.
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

/// Visits each turn `member` can take in the state it holds.
@_documentation(visibility: internal)
@inlinable
public func _memberTurns<Member: _LinkedModel, E: Error>(_ member: Member, _ visit: (_MemberTurn) throws(E) -> Void) throws(E) {
    try member._turns { turn throws(E) in try visit(_MemberTurn(turn)) }
}

/// A member that is no `_LinkedModel` (one that holds linked copies, say) has no turns its holder can take: the composer
/// does not compose its holder (`_LinkWiring.owned`), and the system machine runs it.
@_documentation(visibility: internal)
@inlinable
public func _memberTurns<Member, E: Error>(_: Member, _: (_MemberTurn) throws(E) -> Void) throws(E) {}

/// Takes `turn`, one `_memberTurns` listed, on `member` in place.
@_documentation(visibility: internal)
@inlinable
public func _memberTake<Member: _LinkedModel>(_ turn: _MemberTurn, on member: inout Member) -> Bool {
    guard let turn = turn.turn as? Member._Turn else { preconditionFailure("A member takes only its own turns.") }
    return member._take(turn)
}

// swiftlint:disable unavailable_function
/// `_memberTurns` lists no turn of a member that is no `_LinkedModel`, so none is taken.
@_documentation(visibility: internal)
public func _memberTake<Member>(_: _MemberTurn, on _: inout Member) -> Bool {
    preconditionFailure("A member that is no _LinkedModel has no turns to take.")
}
// swiftlint:enable unavailable_function

/// The most a member's `turn` sends on each of its links, port 0 its outputs.
@_documentation(visibility: internal)
@inlinable
public func _memberSends<Member: _LinkedModel>(_ turn: _MemberTurn, of _: Member.Type) -> LinkSlots {
    guard let turn = turn.turn as? Member._Turn else { preconditionFailure("A member takes only its own turns.") }
    return Member._sends(turn)
}

/// A member that is no `_LinkedModel` has no turns (`_memberTurns`).
@_documentation(visibility: internal)
@inlinable
public func _memberSends<Member>(_: _MemberTurn, of _: Member.Type) -> LinkSlots { LinkSlots([]) }

/// The most a member's `turn` sends on the link `role` its holder gives it, which the holder sends in its place
/// (`_LinkedHolding.forward`): 0 when the member has no such link.
@_documentation(visibility: internal)
@inlinable
public func _memberSends<Member: _LinkedModel>(_ turn: _MemberTurn, of _: Member.Type, onLink role: String) -> Int {
    guard let turn = turn.turn as? Member._Turn else { preconditionFailure("A member takes only its own turns.") }
    return Member._linkPort(role).map { Member._sends(turn)[$0] } ?? 0
}

/// A member that is no `_LinkedModel` has no turns (`_memberTurns`).
@_documentation(visibility: internal)
@inlinable
public func _memberSends<Member>(_: _MemberTurn, of _: Member.Type, onLink _: String) -> Int { 0 }

/// The most one call of the owned member `Member`'s action written `action` sends on the link `role` its holder gives
/// it: unbounded for a member that does not count it.
@_documentation(visibility: internal)
public func _givenSends<Member>(_: Member.Type, action: String, onLink role: String) -> Int {
    guard let model = Member.self as? any _LinkedModel.Type else { return _unboundedSaid }
    return model._linkMost(byAction: action, on: role) ?? _unboundedSaid
}
