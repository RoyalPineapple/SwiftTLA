/// A configuration can include an application type that has no checked value representation.
@_documentation(visibility: internal)
public func _systemParameter(_ name: String, _ value: any Sendable) throws -> TLAStateProjection.Entry {
    guard let token = TLAStateProjection.Token(validating: name),
          let field = value as? any TLAValueConvertible, field.sourceIssue == nil else {
        throw TLAStateProjectionDiagnostic.invalidValue(path: name)
    }
    return .init(token: token, value: field.tlaValue)
}

/// A turn of a composed model. Only the chosen path is recorded.
public struct RecordedTurn: Codable, Equatable, Sendable {
    public struct Move: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case parent, member, handler, delivery }
        public let kind: Kind
        public let path: String
        public let action: String
        public let location: AuthoredBranchLocation?
        /// The member output that invoked this handler, including outputs handled inline.
        public internal(set) var output: Message?
    }

    public struct Message: Codable, Equatable, Sendable {
        public let sender: String
        public let receiver: String
        public let effect: String
        public let arguments: [TLAValue]
        public internal(set) var address: LinkedReturnAddress?
        /// The message as Swift writes it: `call(number: 2, item: blt)`. A report prints this; `arguments` holds the
        /// checked values.
        public let text: String

        static func output(_ request: TransitionEffectObservation, from sender: String, inputs: [String: String] = [:]) throws -> Self {
            try .init(sender: sender, receiver: request.address?.caller ?? "self", effect: request.baseName,
                      arguments: request.arguments.map { try $0.formalValue }, address: request.address,
                      text: request.swiftText(inputs: inputs))
        }

        func under(_ role: String) -> Self {
            func path(_ name: String) -> String { name == "self" ? role : role + "." + name }
            return Self(sender: path(sender), receiver: path(receiver),
                        effect: effect, arguments: arguments, address: address, text: text)
        }

        /// The checked values identify a message. Its text is for a reader.
        public static func == (left: Self, right: Self) -> Bool {
            left.sender == right.sender && left.receiver == right.receiver && left.effect == right.effect
                && left.arguments == right.arguments && left.address == right.address
        }
    }

    public struct Events: Codable, Equatable, Sendable {
        public internal(set) var moves: [Move] = []
        public internal(set) var queued: [Message] = []
        public internal(set) var delivered: [Message] = []
        public internal(set) var pending: [Message] = []

        func under(_ role: String) -> Self {
            func path(_ name: String) -> String { name == "self" ? role : role + "." + name }
            func nested(_ message: Message) -> Message { message.under(role) }
            return Self(moves: moves.map {
                .init(kind: $0.kind == .parent ? .member : $0.kind, path: path($0.path),
                      action: $0.action, location: $0.location, output: $0.output.map(nested))
            }, queued: queued.map(nested), delivered: delivered.map(nested), pending: pending.map(nested))
        }

        mutating func append(_ other: Self) {
            moves += other.moves
            queued += other.queued
            delivered += other.delivered
            pending += other.pending
        }
    }

    public let events: Events
    // The check runs in another process. Keep the grounded call and projected values separate from display text.
    package let call: FormalActionCall?
    package let state: [Field]
    package let configuration: [Field]?
    package var choice: RecordedChoice?
    package var inside: Int?
    package var emitted: [Message]?
    package var reply: Message?

    package struct Field: Codable, Equatable, Sendable {
        let name: String
        let value: TLAValue

        init(_ entry: TLAStateProjection.Entry) {
            name = entry.token.description
            value = entry.value
        }
    }
}

/// A push committed by the router. Keep the typed payload and the concrete
/// role at publication, even if the same turn removes or replaces the sender.
/// Only rendering converts payloads to checked values and presentation text.
@_documentation(visibility: internal)
public struct _WirePost: Equatable, Sendable {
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

extension SystemMachine {
    public func _recordedTurn(_ action: Action?, from before: Identity?, to after: Identity) throws -> RecordedTurn? {
        try recordedTurn(action, from: before, to: after, receipt: nil)
    }

    func record(_ input: any Hashable & Sendable, from before: SystemSnapshot, to after: SystemSnapshot,
                receipt: TurnReceipt?) throws -> RecordedTurn? {
        guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
        return try recordedTurn(action, from: before, to: after, receipt: receipt)
    }

    private func recordedTurn(_ action: Action?, from before: Identity?, to after: Identity,
                              receipt: TurnReceipt?) throws -> RecordedTurn? {
        if action != nil, before == nil || receipt == nil { return nil }
        // The sender may be retired by the very occurrence we are displaying.
        // Resolve its label and delivery from that occurrence's original roster.
        let source = Self.reportParts(before)
        let destination = Self.reportParts(after)
        let call = try action.map { action in try Self.formalCall(for: action) { (source.states, source.wires) } }
        let events = try Self.events(action, from: source, to: destination, receipt: receipt)
        let state = try Self.project(after, layout: .flat, parts: destination)
        var turn = RecordedTurn(events: events, call: call, state: state.entries.map(RecordedTurn.Field.init),
                                configuration: before == nil ? try? configuration.formalParameters().entries.map(RecordedTurn.Field.init) : nil)
        turn.choice = receipt?.choice
        turn.inside = receipt?.inside
        if let reply = receipt?.reply { turn.reply = try .output(reply, from: "self") }
        if let outputs = receipt?.outputs, !outputs.isEmpty {
            turn.emitted = try outputs.map { try .output($0, from: "self") }
        }
        return turn
    }

    /// The enclosing projection already includes this member's fields. A
    /// nested delivery contributes its events without building a second turn.
    func nestedEvents(_ input: (any Hashable & Sendable)?, from before: SystemSnapshot?,
                      receipt: TurnReceipt?) throws -> RecordedTurn.Events {
        let action = try input.map { input in
            guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
            return action
        }
        return try Self.events(action, from: Self.reportParts(before), to: Self.reportParts(snapshot), receipt: receipt)
    }

    private static func events(_ action: Action?, from source: ReportParts, to destination: ReportParts,
                               receipt: TurnReceipt?) throws -> RecordedTurn.Events {
        var events = RecordedTurn.Events()
        if !Spec._hasLinkedMembers {
            guard let action else { return events }
            events = try Self.ownedLabel(action, in: source.states)
            if let receipt { events.moves += try receipt.taken.map { try $0.move() } }
            return events
        }
        let members = Spec.members
        let selected = action.flatMap { Self.memberAction($0) }
        if let action, let own = Spec._ownAction(action) {
            events = Self.ownerLabel(own)
        }
        let previous = source.wires
        let oldQueues = source.queues
        let newQueues = destination.queues
        let delivery = receipt?.inside.flatMap { site in
            site > 0 && site <= previous.count ? site - 1 : nil
        }
        if let delivery {
            guard previous[delivery].delivery == action, oldQueues.indices.contains(delivery),
                  !oldQueues[delivery].pending.isEmpty else { throw SystemMachineError.memberMismatch }
        }
        for (index, member) in members.enumerated() {
            let input = selected?.0 == index ? selected?.1 : nil
            let wire = delivery.map { previous[$0] }
            let sent = wire?.carried != nil && wire?.linkedMember == index
            let message = sent ? delivery.flatMap { oldQueues[$0].pending.first } : nil
            // A dictionary of copies shows its changes in its fields; only a member that is one model has moves.
            guard let machine = destination.states[index].base else { continue }
            events.append(try Self.memberEvents(machine, role: member.role,
                before: source.states.isEmpty ? nil : source.states[index], action: input, delivered: message, receipt: receipt?.nested[index]))
        }
        if let receipt { events.moves += try receipt.taken.map { try $0.move() } }
        if let delivery, let head = oldQueues[delivery].pending.first {
            events.delivered.append(try previous[delivery].message(head, in: members))
        }
        if let receipt { events.queued += try receipt.posts.map { try $0.message() } }
        for (index, wire) in destination.wires.enumerated() {
            events.pending += try newQueues[index].pending.map { try wire.message($0, in: members) }
        }
        return events
    }
}
