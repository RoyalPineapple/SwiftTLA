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
    @TaskLocal static var collecting = false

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

        static func output(_ request: TransitionEffectObservation, from sender: String) throws -> Self {
            try .init(sender: sender, receiver: "self", effect: request.baseName,
                      arguments: request.arguments.map { try $0.formalValue })
        }

        package var label: String {
            arguments.isEmpty ? effect : effect + "(" + arguments.map(\.description).joined(separator: ", ") + ")"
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
                      effect: message.effect, arguments: message.arguments)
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

    package struct Field: Codable, Equatable, Sendable {
        let name: String
        let value: TLAValue

        init(_ entry: TLAStateProjection.Entry) {
            name = entry.token.description
            value = entry.value
        }
    }
}

protocol RecordedSystem {
    var turnMoves: [RecordedTurn.Move]? { get }
}

extension SystemWire {
    func message(_ request: TransitionEffectObservation, in members: [SystemMember<Spec>]) throws -> RecordedTurn.Message {
        if carried != nil {
            // LinkedDoor puts the action name before its checked arguments.
            guard let action = request.arguments.first, action.label == "action",
                  case .string(let name) = try action.formalValue else { throw TransitionEffectError.invalidRequest }
            return try .init(sender: "self", receiver: receiverRole(in: members), effect: name,
                             arguments: request.arguments.dropFirst().map { try $0.formalValue })
        }
        return try .output(request, from: senderRole(in: members))
    }
}

extension SystemMachine: RecordedSystem {
    public static var _actionLocations: [String: AuthoredBranchLocation] {
        Spec.members.first(where: { $0.role == "self" })?.locations() ?? [:]
    }

    func tracedOutcomes(_ action: Action) throws -> [(machine: Self, requests: [TransitionEffectObservation])] {
        try RecordedTurn.$collecting.withValue(true) { try _liveInputOutcomes(action) }
    }

    public func _recordedTurn(_ action: Action?, from before: Snapshot?, to after: Snapshot) throws -> RecordedTurn? {
        // Search coalesces equal arrivals. Recreate its first matching transition to recover the
        // actual inline handlers, even when a handler changed no fields. Replay already has that edge.
        if let action, let before, turnMoves == nil {
            let start = Self(members: before.members, queues: before.queues, configuration: before.configuration)
            guard let edge = try start.tracedOutcomes(action).first(where: { $0.machine.snapshot == after }) else {
                throw SystemMachineError.memberMismatch
            }
            return try edge.machine._recordedTurn(action, from: before, to: edge.machine.snapshot)
        }
        var events = RecordedTurn.Events()
        let members = Spec.members
        for (index, member) in members.enumerated() {
            events.append(try member.trace(before?.members[index], after.members[index], index, action))
        }
        if action != nil { events.moves += turnMoves ?? [] }
        for (index, wire) in Spec.wires.enumerated() {
            func message(_ request: TransitionEffectObservation) throws -> RecordedTurn.Message {
                try wire.message(request, in: members)
            }
            // A delivery can enqueue the same value again. Count the pop before taking the newly appended suffix.
            var retained = before?.queues[index][...] ?? []
            if action == wire.delivery {
                guard let head = retained.popFirst() else { throw SystemMachineError.memberMismatch }
                events.delivered.append(try message(head))
            }
            let waiting = after.queues[index]
            guard waiting.starts(with: retained) else { throw SystemMachineError.memberMismatch }
            events.queued += try waiting.dropFirst(retained.count).map(message)
            events.pending += try waiting.map(message)
        }
        return try RecordedTurn(events: events, call: action.map(formalCall),
                                state: formalProjection(of: after).entries.map(RecordedTurn.Field.init),
                                configuration: before == nil ? try? configuration.formalParameters().entries.map(RecordedTurn.Field.init) : nil)
    }
}
