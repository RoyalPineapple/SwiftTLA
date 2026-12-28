/// The checker asks for these sites only when it has a trace to explain.
@_documentation(visibility: internal)
public struct SystemOutputSite<Spec: SystemSpecification>: Sendable {
    let sender: Int
    let method: String
    let location: AuthoredBranchLocation?
    let run: @Sendable (inout Spec.Model, TransitionEffectObservation, Int?) throws -> Void

    public init<Sender: SystemMemberMachine & LiveMachine>(
        from sender: Int, _: Sender.Type, method: String, location: AuthoredBranchLocation?,
        handler: @escaping @Sendable (inout Spec.Model, Sender.Output) throws -> Void
    ) {
        self.sender = sender
        self.method = method
        self.location = location
        run = { model, message, _ in try handler(&model, Sender._liveOutput(message)) }
    }

    /// The `@Outputs` method that takes the outputs of the copies in a dictionary member. A trace names the dictionary,
    /// and the copy's fields show which one spoke.
    public init<Sender: SystemMemberMachine & LiveMachine>(
        copiesFrom sender: Int, _: Sender.Type, method: String, location: AuthoredBranchLocation?,
        handler: @escaping @Sendable (inout Spec.Model, Sender.Output, MemberID<Sender.SystemModel>) throws -> Void
    ) {
        self.sender = sender
        self.method = method
        self.location = location
        run = { model, message, number in
            guard let number else { throw SystemMachineError.memberMismatch }
            try handler(&model, Sender._liveOutput(message), MemberID(number: number))
        }
    }

    func move(_ output: TransitionEffectObservation) throws -> RecordedTurn.Move {
        let message = try RecordedTurn.Message.output(output, from: Spec.members[sender].role)
        return .init(kind: .handler, path: "self", action: method, location: location, output: message)
    }
}

/// A checker run that explains a trace: the requests the step made, and the outputs the owned accessors took, in order.
final class ObservedOutputs: Sendable {
    @TaskLocal static var current: ObservedOutputs?
    let log = _AuthoredEffectLog()
    let taken = Locked<[_AuthoredRequest]>([])
}

private protocol RecordedSystem {
    func ownedLabel(_ action: any Hashable & Sendable) throws -> RecordedTurn.Events
    func handler(_ request: _AuthoredRequest) throws -> RecordedTurn.Move?
}

extension SystemMachine: RecordedSystem {
    typealias Selected = (Int, any Hashable & Sendable)

    static func memberAction(_ action: Action) -> Selected? {
        if let inside = Spec._insideAction(action) { return inside }
        for entry in Spec.passthroughs {
            if let input = entry.input?.memberAction(action) { return (entry.member, input) }
        }
        return nil
    }

    static func memberEvents<M: SystemMemberMachine>(
        _ machine: M, role: String, before: SystemMemberState?, action: (any Hashable & Sendable)?,
        delivered: TransitionEffectObservation?
    ) throws -> RecordedTurn.Events {
        let previous = try before?.machine(as: M.self)
        let input = try delivered.map { try LinkedDoorSend.action($0, as: M.Action.self) } ?? (action as? M.Action)
        if let nested = try machine._recordedTurn(input, from: previous?.snapshot, to: machine.snapshot) {
            var events = nested.events.under(role)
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

    /// Name the selected leaf without replaying each ancestor. Only the root
    /// sees the whole handler cascade and can match the recorded arrival.
    func ownedLabel(_ input: any Hashable & Sendable) throws -> RecordedTurn.Events {
        guard let action = input as? Action, let (index, selected) = Self.memberAction(action),
              let member = snapshot.members[index].base else { return .init() }
        let role = Spec.members[index].role
        if let nested = member as? any RecordedSystem {
            return try nested.ownedLabel(selected).under(role)
        }
        return try Self.memberEvents(member, role: role, before: nil, action: selected, delivered: nil)
    }

    func ownedEvents(_ action: Action, after: Snapshot) throws -> RecordedTurn.Events? {
        var events = try ownedLabel(action)
        let marked = Spec.requesting(try _systemModelForStep(), base: 0)
        guard let root = marked as? any _LinkedComposable else { throw SystemMachineError.memberMismatch }
        var observation: (taken: [_AuthoredRequest], outputs: [TransitionEffectObservation])?
        var ambiguous = false
        do {
            try visitOwned(root, selected: action, quiet: false, supplied: true, recording: after,
                           recorded: { taken, outputs in
                guard let first = observation else { observation = (taken, outputs); return }
                if first.outputs != outputs || !first.taken.elementsEqual(taken, by: {
                    $0.requester == $1.requester && $0.output == $1.output
                }) { ambiguous = true }
            }) { _ in true }
        } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
        guard let first = observation else { throw SystemMachineError.memberMismatch }
        guard !ambiguous else { return nil }
        for request in first.taken {
            guard let move = try handler(request) else { throw SystemMachineError.memberMismatch }
            events.moves.append(move)
        }
        return events
    }

    /// The `@Outputs` method that takes `request`, or nil when no method of this model takes it: the output leaves the
    /// model, and the model holding it takes it as an output of this member.
    func handler(_ request: _AuthoredRequest) throws -> RecordedTurn.Move? {
        let (box, rest) = SystemRequestMarks.split(request.requester)
        let site = Spec._outputSites.first { $0.sender == box }
        if rest == 0 || Spec.members[box].isCopies && SystemRequestMarks.split(rest).rest == 0 {
            return try site?.move(request.output)
        }
        // A member with members of its own, such as an owned model holding a link, marks its requests one level down.
        // An output its own methods do not take is the member's output here.
        if let nested = snapshot.members[box].base.flatMap({ $0 as? any RecordedSystem }),
           let move = try nested.handler(.init(requester: rest, output: request.output)) {
            return RecordedTurn.Events(moves: [move]).under(Spec.members[box].role).moves[0]
        }
        return try site?.move(request.output)
    }

    func handlers(_ action: Action, _ selected: Selected?, _ delivery: Int?, _ after: Snapshot) throws -> [RecordedTurn.Move] {
        if let delivery {
            let wire = wires[delivery]
            guard wire.carried == nil, snapshot.queues[delivery].first?.address == nil else { return [] }
            guard let output = snapshot.queues[delivery].first,
                  let site = Spec._outputSites.first(where: { $0.sender == wire.sender }) else {
                throw SystemMachineError.memberMismatch
            }
            var queues = snapshot.queues
            queues[delivery].removeFirst()
            return try [site.move(output)] + inlineHandlers(action, queues, after) { try site.run(&$0, output, wire.copyNumber) }
        }
        if let turns = Spec._wholeTurns, Spec._insideAction(action)?.0 == 0 {
            guard let turn = turns(try _systemModelForStep()).first(where: { $0.binding.action == action }) else {
                throw SystemMachineError.memberMismatch
            }
            return try inlineHandlers(action, snapshot.queues, after) { try Spec.takeWholeTurn(turn, on: &$0) }
        }
        guard let (index, input) = selected else { return [] }
        if let own = input as? Spec.OwnAction, Spec._insideAction(action) == nil {
            return try inlineHandlers(action, snapshot.queues, after) {
                try Spec.perform(own, on: &$0)
            }
        }
        guard let site = Spec._outputSites.first(where: { $0.sender == index }),
              let handler = Spec.handlers.first(where: { $0.sender == index }) else { return [] }
        // An owned process emits its requests outside the parent's accessor.
        for number in 1..<(layout.memberCounts[index] + 1) {
            var match: [RecordedTurn.Move]?
            try Spec.members[index].inside(snapshot.members[index], index, number, action) { turn, event in
                guard match == nil, case .step(let step, _, _) = event, try reaches(after, via: step, turn, snapshot.queues) else { return }
                match = try step.requests.compactMap { sent in
                    guard !LinkedDoorSend.isDoorMessage(sent.request),
                          !handler.dropped.contains(sent.request.baseName) else { return nil }
                    return try site.move(sent.request)
                }
            }
            if let match { return match }
        }
        return []
    }

    private func reaches(_ after: Snapshot, via step: SystemBoxStep, _ action: Action,
                         _ queues: [[TransitionEffectObservation]]) throws -> Bool {
        var found = false
        try sending(step, onto: queues, as: action) { next in
            if next?.member.snapshot == after { found = true }
        }
        return found
    }

    /// The graph keeps the first edge to each distinct arrival. Match that edge before keeping any
    /// observations. A refused attempt or another choice can run different handlers.
    private func inlineHandlers(_ action: Action, _ queues: [[TransitionEffectObservation]], _ after: Snapshot,
                                _ body: (inout Spec.Model) throws -> Void) throws -> [RecordedTurn.Move] {
        guard Spec.members.contains(where: { !$0.isLinked && $0.role != "self" }) else { return [] }
        let models = SystemModels(members: snapshot.members, configuration: snapshot.configuration)
        var match: [RecordedTurn.Move]?
        var observed = ObservedOutputs()
        try forEachSuccessor(of: Spec.requesting(Spec.load(models), base: 0), { model in
            observed = ObservedOutputs()
            let taken = observed.taken
            try ObservedOutputs.$current.withValue(observed) {
                try _TakenOutputs.watching({ output, requester in
                    taken.withLock { $0.append(_AuthoredRequest(requester: requester, output: output)) }
                }) { try body(&model) }
            }
            if let failure = observed.log.takeFailure() { throw failure }
        }, { model in
            guard match == nil else { return }
            try Spec.visitStored(model, observed.log.takeRequests(), models) { event in
                guard match == nil, case .step(let step, _, _) = event, try reaches(after, via: step, action, queues) else { return }
                match = try observed.taken.withLock { $0 }.map { request in
                    guard let move = try handler(request) else { throw SystemMachineError.memberMismatch }
                    return move
                }
            }
        })
        guard let match else { throw SystemMachineError.memberMismatch }
        return match
    }
}
