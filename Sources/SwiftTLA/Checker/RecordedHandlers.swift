/// Defer formatting until a report needs this particular occurrence.
struct HandlerInvocation: Equatable, Sendable {
    let owner: String
    let sender: String
    let method: String
    let location: AuthoredBranchLocation?
    let output: TransitionEffectObservation

    func move() throws -> RecordedTurn.Move {
        let message = try RecordedTurn.Message.output(output, from: sender)
        let move = RecordedTurn.Move(kind: .handler, path: "self", action: method, location: location, output: message)
        guard !owner.isEmpty else { return move }
        return RecordedTurn.Events(moves: [move]).under(owner).moves[0]
    }
}

/// Evidence of the actual binding. A nil receipt means observation was off,
/// whereas an empty list records an observed turn with no consumed outputs.
package struct TurnReceipt: Equatable, Sendable {
    let taken: [HandlerInvocation]
    let nested: [Int: TurnReceipt]
    package let choice: RecordedChoice?
    let inside: Int?
    let outputs: [TransitionEffectObservation]
    let posts: [_WirePost]
    let reply: TransitionEffectObservation?

    init(taken: [HandlerInvocation], nested: [Int: TurnReceipt] = [:],
         inside: Int?, outputs: [TransitionEffectObservation],
         posts: [_WirePost] = [], reply: TransitionEffectObservation? = nil, choice: RecordedChoice? = nil) {
        self.reply = reply
        self.posts = posts
        self.taken = taken
        self.nested = nested
        self.inside = inside
        self.outputs = outputs
        self.choice = choice
    }

    package static func recording<R>(_ body: () throws -> R) rethrows -> R {
        try _TakenOutputs.reporting(body)
    }
}

extension MachineStep {
    /// A leaf has no handler cascade. Preserve its selected bindings at the
    /// same callback as an enclosing holder, before the next odometer advance.
    func recordedBinding() -> (receipt: TurnReceipt?, choice: RecordedChoice?) {
        switch binding {
        case .observed(let receipt): return (receipt, receipt.choice)
        case .settled(let choice): return (nil, choice)
        case .live(_, let receipt?): return (receipt, receipt.choice)
        case .live: break
        }
        let binding = sender?.recorded(inside: inside)
        guard _TakenOutputs.recording, let choice = binding,
              !choice.taken.isEmpty || !outputs.isEmpty || reply != nil else { return (nil, binding) }
        return (TurnReceipt(taken: [], inside: inside, outputs: outputs, reply: reply, choice: choice), choice)
    }

    package func recordedReceipt() -> TurnReceipt? {
        guard _TakenOutputs.recording else { return receipt }
        return recordedBinding().receipt
    }
}

extension Dictionary where Key == Int, Value == TurnReceipt {
    /// Index by path position, preserving repeated slots and implicit stutters.
    func onPath(_ edges: [Int]) -> Self {
        guard !isEmpty else { return [:] }
        var result: Self = [:]
        for (index, edge) in edges.enumerated() {
            if let receipt = self[edge] { result[index + 1] = receipt }
        }
        return result
    }
}

extension StateMachine {
    /// A witness carries the receipt of its own edge, never a lookup by endpoints.
    package func _recordedTurn(_ action: Action?, from before: Identity?, to after: Identity,
                               receipt: TurnReceipt?) throws -> RecordedTurn? {
        guard let system = self as? any RecordedSystem, let action, let before else {
            return try _recordedTurn(action, from: before, to: after)
        }
        guard let source = before as? SystemSnapshot, let target = after as? SystemSnapshot else {
            throw SystemMachineError.memberMismatch
        }
        return try system.record(action, from: source, to: target, receipt: receipt)
    }
}

private protocol RecordedSystem {
    func record(_ input: any Hashable & Sendable, from: SystemSnapshot, to: SystemSnapshot,
                receipt: TurnReceipt?) throws -> RecordedTurn?
    var snapshot: SystemSnapshot { get }
    func nestedEvents(_ input: (any Hashable & Sendable)?, from before: SystemSnapshot?,
                      receipt: TurnReceipt?) throws -> RecordedTurn.Events
    static func ownedLabel(_ action: any Hashable & Sendable, in parts: [SystemMemberState]) throws -> RecordedTurn.Events
}

extension SystemMachine: RecordedSystem {
    static func memberEvents<M: SystemMemberMachine>(
        _ machine: M, role: String, before: SystemMemberState?, action: (any Hashable & Sendable)?,
        delivered: TransitionEffectObservation?, receipt: TurnReceipt? = nil
    ) throws -> RecordedTurn.Events {
        let previous = try before?.machine(as: M.self)
        let input = try delivered.map { try LinkedDoorSend.action($0, as: M.Action.self) } ?? (action as? M.Action)
        if let nested = machine as? any RecordedSystem {
            var events = try nested.nestedEvents(input, from: previous?.snapshot as? SystemSnapshot, receipt: receipt).under(role)
            if delivered != nil, let first = events.moves.first {
                events.moves[0] = .init(kind: .delivery, path: first.path, action: first.action, location: first.location)
            }
            return events
        }
        guard let input else { return .init() }
        let name = _reportValue(input)
        let method = String(name.prefix { $0 != "(" })
        let kind: RecordedTurn.Move.Kind = delivered != nil ? .delivery : role == "self" ? .parent : .member
        let move = RecordedTurn.Move(kind: kind, path: role, action: delivered == nil ? name : method,
                                     location: M._actionLocations[method])
        return .init(moves: [move])
    }

    static func ownerLabel(_ own: Spec.OwnAction) -> RecordedTurn.Events {
        let name = _reportValue(own)
        let method = String(name.prefix { $0 != "(" })
        return .init(moves: [.init(kind: .parent, path: "self", action: name, location: Spec._ownerLocation(method))])
    }

    /// Name the selected leaf without replaying each ancestor. Only the root
    /// sees the whole handler cascade and can match the recorded arrival.
    static func ownedLabel(_ input: any Hashable & Sendable, in parts: [SystemMemberState]) throws -> RecordedTurn.Events {
        guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
        if let own = Spec._ownAction(action) {
            return Self.ownerLabel(own)
        }
        guard let (index, selected) = Spec._insideAction(action),
              let member = parts[index].base else { return .init() }
        let role = Spec.members[index].role
        if let nested = member as? any RecordedSystem {
            return try type(of: nested).ownedLabel(selected, in: nested.snapshot.members).under(role)
        }
        return try Self.memberEvents(member, role: role, before: nil, action: selected, delivered: nil)
    }
}
