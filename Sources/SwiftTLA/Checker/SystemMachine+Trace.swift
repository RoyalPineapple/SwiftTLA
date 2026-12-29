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
            func nested(_ message: Message) -> Message {
                .init(sender: path(message.sender), receiver: path(message.receiver),
                      effect: message.effect, arguments: message.arguments, address: message.address, text: message.text)
            }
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

    package struct Field: Codable, Equatable, Sendable {
        let name: String
        let value: TLAValue

        init(_ entry: TLAStateProjection.Entry) {
            name = entry.token.description
            value = entry.value
        }
    }
}

extension SystemWire {
    func message(_ request: TransitionEffectObservation, in members: [SystemMember<Spec>]) throws -> RecordedTurn.Message {
        if carried != nil {
            // LinkedDoor puts the action name before its checked arguments.
            guard let action = request.arguments.first, action.label == "action",
                  case .string(let name) = try action.formalValue else { throw TransitionEffectError.invalidRequest }
            return try .init(sender: request.address?.caller ?? "self", receiver: receiverRole(in: members), effect: name,
                             arguments: request.arguments.dropFirst().map { try $0.formalValue }, address: request.address,
                             text: request.swiftText())
        }
        return try .output(request, from: senderRole(in: members), inputs: members[linkedMember].inputNames)
    }
}

extension SystemMachine {
    public func _recordedTurn(_ action: Action?, from before: Snapshot?, to after: Snapshot) throws -> RecordedTurn? {
        try recordedTurn(action, from: before, to: after, receipt: nil)
    }

    func record(_ input: any Hashable & Sendable, from before: SystemSnapshot, to after: SystemSnapshot,
                receipt: TurnReceipt?) throws -> RecordedTurn? {
        guard let action = input as? Action else { throw SystemMachineError.memberMismatch }
        return try recordedTurn(action, from: before, to: after, receipt: receipt)
    }

    private func recordedTurn(_ action: Action?, from before: Snapshot?, to after: Snapshot,
                              receipt: TurnReceipt?) throws -> RecordedTurn? {
        var events = RecordedTurn.Events()
        let members = Spec.members
        let selected = action.flatMap { Self.memberAction($0) }
        // The reporter holds the initial machine. Resolve the call where it was enabled, even if it removed its sender.
        let start = before.map { state in
            var machine = self
            machine.snapshot = state
            return machine
        }
        func record(_ events: RecordedTurn.Events) throws -> RecordedTurn {
            var turn = try RecordedTurn(events: events, call: action.map { try (start ?? self).formalCall(for: $0) },
                             state: formalProjection(of: after).entries.map(RecordedTurn.Field.init),
                             configuration: before == nil ? try? configuration.formalParameters().entries.map(RecordedTurn.Field.init) : nil)
            turn.choice = receipt?.choice
            turn.inside = receipt?.inside
            if let outputs = receipt?.outputs, !outputs.isEmpty {
                turn.emitted = try outputs.map { try .output($0, from: "self") }
            }
            return turn
        }
        if after.owned != nil {
            if let action, let start {
                guard let receipt else { return nil }
                events = try start.ownedLabel(action)
                events.moves += try receipt.taken.map { try $0.move() }
            }
            return try record(events)
        }
        if action != nil, receipt == nil { return nil }
        if let action, let own = Spec._ownAction(action) {
            events = Self.ownerLabel(own)
        }
        let previous = start?.wires ?? []
        let delivery = previous.firstIndex { $0.delivery == action }
        for (index, member) in members.enumerated() {
            let input = selected?.0 == index ? selected?.1 : nil
            let wire = delivery.map { previous[$0] }
            let sent = wire?.carried != nil && wire?.linkedMember == index
            let message = sent ? delivery.flatMap { before?.queues[$0].pending.first } : nil
            // A dictionary of copies shows its changes in its fields; only a member that is one model has moves.
            guard let machine = after.members[index].base else { continue }
            events.append(try Self.memberEvents(machine, role: member.role,
                before: before?.members[index], action: input, delivered: message, receipt: receipt?.nested[index]))
        }
        if let receipt { events.moves += try receipt.taken.map { try $0.move() } }
        if let delivery, let head = before?.queues[delivery].pending.first {
            events.delivered.append(try previous[delivery].message(head, in: members))
        }
        for (index, wire) in Self.wires(for: after.members).enumerated() {
            func message(_ request: TransitionEffectObservation) throws -> RecordedTurn.Message {
                try wire.message(request, in: members)
            }
            let old = previous.firstIndex { $0.delivery == wire.delivery }
            var retained = old.flatMap { before?.queues[$0].pending[...] } ?? []
            if action == wire.delivery { _ = retained.popFirst() }
            let waiting = after.queues[index].pending
            // Retirement changes the address in place without sending a second request.
            for index in retained.indices where index - retained.startIndex < waiting.count {
                if waiting[index - retained.startIndex].address?.retired == true { retained[index].address?.retired = true }
            }
            if !waiting.starts(with: retained) {
                guard wire.copyNumber != nil else { throw SystemMachineError.memberMismatch }
                retained = []
            }
            events.queued += try waiting.dropFirst(retained.count).map(message)
            events.pending += try waiting.map(message)
        }
        return try record(events)
    }
}
