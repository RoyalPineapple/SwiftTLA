/// Defer formatting until a report needs this particular occurrence.
@usableFromInline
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
        return move.under(owner)
    }
}

/// A push committed by the router. Keep the typed payload and the concrete
/// role at publication, even if the same turn removes or replaces the sender.
/// Only rendering converts payloads to checked values and presentation text.
struct _WirePost: Equatable, Sendable {
    let request: TransitionEffectObservation
    let role: String
    let inputs: [String: String]?
    var owner = ""

    func under(_ role: String) -> Self {
        var scoped = self
        scoped.owner = owner.isEmpty ? role : role + "." + owner
        return scoped
    }

    func message() throws -> RecordedTurn.Message {
        let message: RecordedTurn.Message
        if let inputs {
            message = try .output(request, from: role, inputs: inputs)
        } else {
            guard let action = request.arguments.first, action.label == "action",
                  case .string(let name) = try action.formalValue else { throw TransitionEffectError.invalidRequest }
            message = try .init(sender: request.address?.caller ?? "self", receiver: role, effect: name,
                                arguments: request.arguments.dropFirst().map { try $0.formalValue }, address: request.address,
                                text: request.swiftText())
        }
        guard !owner.isEmpty else { return message }
        return message.under(owner)
    }
}

extension SystemWire {
    func publication(_ request: TransitionEffectObservation, in members: [SystemMember<Spec>]) -> _WirePost {
        .init(request: request, role: path(in: members), inputs: carried == nil ? members[linkedMember].inputNames : nil)
    }

    func message(_ request: TransitionEffectObservation, in members: [SystemMember<Spec>]) throws -> RecordedTurn.Message {
        try publication(request, in: members).message()
    }
}

/// Evidence of the actual binding. A checked system turn retains its site
/// even if it consumed no outputs.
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
}

extension MachineStep {
    /// A leaf has no handler cascade. Preserve its selected bindings at the
    /// same callback as an enclosing holder, before the next odometer advance.
    func recordedBinding(retainEmpty: Bool = false) -> (receipt: TurnReceipt?, choice: RecordedChoice?) {
        let script: RecordedChoice?
        switch binding {
        case .observed(let receipt), .live(_, let receipt?): return (receipt, receipt.choice)
        case .settled(let choice): script = choice
        case .live(let choices, nil): script = choices?.recorded(inside: inside)
        }
        if !retainEmpty {
            guard let script, !script.taken.isEmpty || !outputs.isEmpty || reply != nil else { return (nil, script) }
        }
        return (TurnReceipt(taken: [], inside: inside, outputs: outputs, reply: reply, choice: script), script)
    }

    package func recordedReceipt() -> TurnReceipt? {
        recordedBinding().receipt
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

private extension RecordedTurn.Message {
    static func output(_ request: TransitionEffectObservation, from sender: String, inputs: [String: String] = [:]) throws -> Self {
        try .init(sender: sender, receiver: request.address?.caller ?? "self", effect: request.baseName,
                  arguments: request.arguments.map { try $0.formalValue }, address: request.address,
                  text: request.swiftText(inputs: inputs))
    }

    func under(_ role: String) -> Self {
        Self(sender: RecordedTurn.path(sender, under: role), receiver: RecordedTurn.path(receiver, under: role),
             effect: effect, arguments: arguments, address: address, text: text)
    }
}

private extension RecordedTurn.Move {
    func under(_ role: String) -> Self {
        Self(kind: kind == .parent ? .member : kind, path: RecordedTurn.path(path, under: role),
             action: action, location: location, output: output?.under(role))
    }
}

extension StateMachine {
    /// A witness carries the receipt of its own edge, never a lookup by endpoints.
    package func _recordedTurn(_ action: Action?, from before: Identity?, to after: Identity,
                               receipt: TurnReceipt?) throws -> RecordedTurn? {
        guard let action, let before, let owner = Self.self as? any LinkedProvider.Type else {
            return try _recordedTurn(action, from: before, to: after)
        }
        guard let receipt else { return nil }
        func project<P: LinkedProvider>(_: P.Type) throws -> RecordedTurn {
            guard let source = before as? SystemSnapshot<P.Declaration>, let destination = after as? SystemSnapshot<P.Declaration>,
                  let selected = action as? P.Declaration.Action else {
                throw ModelCompositionError.invalidEvidence(owner: P.Declaration.name, site: receipt.inside, problem: .incompatibleTurn)
            }
            return try RecordedTurn.project(P.Declaration.self, selected, from: source, to: destination, receipt: receipt)
        }
        return try project(owner)
    }
}

extension SystemSnapshot {
    /// Roots and implicit stutters have no incoming physical occurrence.
    public func _recordedTurn(_ action: Action?, from before: Identity?, to after: Identity) throws -> RecordedTurn? {
        guard action == nil else { return nil }
        return try RecordedTurn.project(Spec.self, nil, from: before, to: after, receipt: nil,
                                        configuration: before == nil ? configuration : nil)
    }
}

private extension RecordedTurn {
    static func path(_ name: String, under role: String) -> String { name == "self" ? role : role + "." + name }

    static func project<S: SystemSpecification>(_ spec: S.Type, _ action: S.Action?, from before: SystemSnapshot<S>?,
                                                to after: SystemSnapshot<S>, receipt: TurnReceipt?,
                                                configuration: S.Configuration? = nil) throws -> Self {
        // A sender can be retired by the occurrence being displayed. Resolve the
        // physical label and the delivered head against its original roster.
        let source = SystemSnapshot<S>.reportParts(before)
        let destination = SystemSnapshot<S>.reportParts(after)
        let call = try action.map { action in try SystemSnapshot<S>.formalCall(for: action) { (source.states, source.wires) } }
        let events = try Events(spec, action, from: source, to: destination, receipt: receipt)
        let state = try SystemSnapshot<S>.project(after, layout: .flat, parts: destination)
        var turn = Self(events: events, call: call, state: state.entries.map(Field.init),
                        configuration: try? configuration?.formalParameters().entries.map(Field.init),
                        choice: receipt?.choice, inside: receipt?.inside)
        if let reply = receipt?.reply { turn.reply = try .output(reply, from: "self") }
        if let outputs = receipt?.outputs, !outputs.isEmpty {
            turn.emitted = try outputs.map { try .output($0, from: "self") }
        }
        return turn
    }
}

private extension RecordedTurn.Events {
    init<S: SystemSpecification>(_ spec: S.Type, _ action: S.Action?, from source: SystemSnapshot<S>.ReportParts,
                                 to destination: @autoclosure () -> SystemSnapshot<S>.ReportParts, receipt: TurnReceipt?) throws {
        self.init()
        if let action, let own = S._ownAction(action) {
            let name = _reportValue(own)
            let method = String(name.prefix { $0 != "(" })
            moves.append(.init(kind: .parent, path: "self", action: name, location: S._ownerLocation(method)))
        }
        if S._hasLinkedMembers {
            try appendNetwork(spec, action, from: source, to: destination(), receipt: receipt)
            return
        }
        guard let action else { return }
        if moves.isEmpty, let (index, input) = S._insideAction(action) {
            // The original owner already retained the entire synchronous cascade.
            // Descend only to label its selected leaf.
            try appendMember(S.members[index], from: source.states[index], to: nil, selected: action,
                             input: input, wire: nil, delivered: nil, receipt: nil)
        }
        if let receipt { moves += try receipt.taken.map { try $0.move() } }
    }

    mutating func appendNetwork<S: SystemSpecification>(_ spec: S.Type, _ action: S.Action?, from source: SystemSnapshot<S>.ReportParts,
                                                        to destination: SystemSnapshot<S>.ReportParts, receipt: TurnReceipt?) throws {
        let members = S.members
        let selected = action.flatMap(S._insideAction)
        let delivery = receipt?.inside.flatMap { site in
            site > 0 && site <= source.wires.count ? site - 1 : nil
        }
        if let delivery {
            guard source.wires[delivery].delivery == action, source.queues.indices.contains(delivery),
                  !source.queues[delivery].pending.isEmpty else {
                throw ModelCompositionError.invalidEvidence(owner: S.name, site: delivery + 1, problem: .incompleteDelivery)
            }
        }
        let wire = delivery.map { source.wires[$0] }
        let head = delivery.flatMap { source.queues[$0].pending.first }
        for (index, member) in members.enumerated() {
            let input = selected?.0 == index ? selected?.1 : nil
            let sent = wire?.carried != nil && wire?.linkedMember == index
            try appendMember(member, from: source.states.isEmpty ? nil : source.states[index],
                             to: destination.states.isEmpty ? nil : destination.states[index],
                             selected: input == nil ? nil : action, input: input,
                             wire: sent ? wire : nil, delivered: sent ? head : nil, receipt: receipt?.nested[index])
        }
        if let receipt { moves += try receipt.taken.map { try $0.move() } }
        if let wire, let head { delivered.append(try wire.message(head, in: members)) }
        if let receipt { queued += try receipt.posts.map { try $0.message() } }
        for (index, wire) in destination.wires.enumerated() {
            pending += try destination.queues[index].pending.map { try wire.message($0, in: members) }
        }
    }

    mutating func appendMember<S: SystemSpecification>(
        _ member: SystemMember<S>, from before: SystemMemberState?, to after: SystemMemberState?,
        selected: S.Action?, input: (any Hashable & Sendable)?, wire: SystemWire<S>?,
        delivered message: TransitionEffectObservation?, receipt: TurnReceipt?
    ) throws {
        if let actionCopy = member.actionCopy {
            // A request names the recipient on the incoming wire. A process
            // turn names its sender in the bound action, even after removal.
            let copy: (number: Int, path: String)?
            if let wire, let number = wire.copyNumber {
                copy = (number, wire.path(in: S.members))
            } else if let selected, let target = actionCopy(selected) {
                copy = target
            } else {
                guard wire == nil, selected == nil, receipt == nil else {
                    throw ModelCompositionError.invalidEvidence(owner: member.role, site: receipt?.inside, problem: .missingCopy)
                }
                copy = nil
            }
            // The occurrence belongs only to the selected copy. Pending queues
            // belong to the entire destination, in its stable copy order.
            var remaining = after?.copies[...] ?? []
            if let copy {
                guard let source = before?.copies.first(where: { $0.number == copy.number }) else {
                    throw ModelCompositionError.missingCopy(role: member.role, id: String(copy.number))
                }
                var destination: SystemMemberCopy?
                if let index = remaining.firstIndex(where: { $0.number == copy.number }) {
                    try appendPending(remaining[..<index], of: member)
                    destination = remaining[index]
                    remaining = remaining[(index + 1)...]
                }
                try appendTurn(member.machineType, role: copy.path, before: source.machine, after: destination?.machine,
                               action: input, delivered: message, receipt: receipt)
            }
            try appendPending(remaining, of: member)
        } else {
            try appendTurn(member.machineType, role: member.role, before: before?.base, after: after?.base,
                           action: input, delivered: message, receipt: receipt)
        }
    }

    mutating func appendPending<S: SystemSpecification>(_ copies: ArraySlice<SystemMemberCopy>, of member: SystemMember<S>) throws {
        guard !copies.isEmpty, let provider = member.provider, provider.hasTransport else { return }
        func path<P: LinkedProvider>(_: P.Type, _ number: Int) -> String {
            "\(member.role)[\(MemberID<P.Declaration.Model>(number: number))]"
        }
        for copy in copies {
            try appendTurn(provider, role: path(provider, copy.number), before: nil, after: copy.machine,
                           action: nil, delivered: nil, receipt: nil)
        }
    }

    mutating func appendTurn<M: SystemMemberMachine>(
        _: M.Type, role: String, before: (any SystemMemberMachine)?, after: (any SystemMemberMachine)?,
        action: (any Hashable & Sendable)?, delivered message: TransitionEffectObservation?, receipt: TurnReceipt?
    ) throws {
        let input = try message.map { try LinkedDoorSend.action($0, as: M.Action.self) } ?? (action as? M.Action)
        if let owner = M.self as? any LinkedProvider.Type {
            // The outer projection includes the member fields. Open the actual
            // child once to read its own declaration and the recorded events.
            func nested<P: LinkedProvider>(_: P.Type) throws -> Self {
                typealias Child = SystemSnapshot<P.Declaration>
                guard before == nil || before is Child, after == nil || after is Child else {
                    throw ModelCompositionError.invalidEvidence(owner: role, site: receipt?.inside, problem: .incompatibleTurn)
                }
                let selected = try input.map { input in
                    guard let selected = input as? P.Declaration.Action else {
                        throw ModelCompositionError.typeMismatch(role, P.Declaration.Action.self, type(of: input))
                    }
                    return selected
                }
                return try Self(P.Declaration.self, selected, from: Child.reportParts(before as? Child),
                                to: Child.reportParts(after as? Child), receipt: receipt)
            }
            let events = try nested(owner)
            for (index, move) in events.moves.enumerated() {
                let scoped = move.under(role)
                if message != nil && index == 0 {
                    moves.append(.init(kind: .delivery, path: scoped.path, action: scoped.action, location: scoped.location))
                } else {
                    moves.append(scoped)
                }
            }
            queued += events.queued.map { $0.under(role) }
            delivered += events.delivered.map { $0.under(role) }
            pending += events.pending.map { $0.under(role) }
        } else if let input {
            let name = _reportValue(input)
            let method = String(name.prefix { $0 != "(" })
            let kind: RecordedTurn.Move.Kind = message != nil ? .delivery : role == "self" ? .parent : .member
            moves.append(.init(kind: kind, path: role, action: message == nil ? name : method, location: M._actionLocations[method]))
        }
    }
}
