/// How a running model whose members are all `@Owned` takes its steps without the system machine: on the author's
/// struct, which the run holds alone, by calling the author's own methods. An input is the model's own action; an
/// inside step is a turn of a member's process, taken through the member's property, whose accessor hands the turn's
/// outputs to the model's `@Outputs` method inside the same step. The checker takes the same steps on copies, through
/// `SystemMachine`; a test compares the two on every state of a run.
///
/// The compiler writes one for a model without a `@Linked` member, a dictionary of copies or a wire
/// (`SystemSpecification._direct`). It names only the own actions and turns that run in place: every refusal comes
/// before the step's first write, so a refused step leaves the struct as it was. Any other step runs on the system
/// machine.
public struct DirectRun<Spec: SystemSpecification>: Sendable {
    /// The own action that the input `action` is, or nil when it is a member's passed-through action.
    let ownAction: @Sendable (Spec.Action) -> Spec.OwnAction?
    /// Runs the own action on the struct in place. False when it runs on a copy.
    let perform: @Sendable (Spec.OwnAction, inout Spec.Model) throws -> Bool
    /// Takes turn `number` of the member in box `box` on the struct: true when it moved, false when the member is not at
    /// that turn, the turn refuses, or it stuttered (changed nothing and said nothing), nil when the turn runs on a copy.
    let turn: @Sendable (Int, Int, inout Spec.Model) throws -> Bool?

    public init(ownAction: @escaping @Sendable (Spec.Action) -> Spec.OwnAction?,
                perform: @escaping @Sendable (Spec.OwnAction, inout Spec.Model) throws -> Bool,
                turn: @escaping @Sendable (Int, Int, inout Spec.Model) throws -> Bool?) {
        self.ownAction = ownAction
        self.perform = perform
        self.turn = turn
    }
}

/// How far a direct run got (`SystemMachine.runDirectly`).
enum DirectRunOutcome {
    /// The run did not start: the machine is as it was, and the input goes to the system machine.
    case declined
    /// The input and every inside step after it ran.
    case finished
    /// The input and some inside steps ran, then an inside step that runs on a copy could be next: the system
    /// machine goes on from `order`, having taken `taken` inside steps.
    case handOver(order: [Int], taken: Int)
}

extension SystemMachine {
    /// Runs the input `action` and the inside steps after it on the author's struct (`DirectRun`), as `MachineRun.run`
    /// runs them on the system machine: the same steps in the same order, round robin. `deliver` gets each step's
    /// outputs with the machine after it.
    mutating func runDirectly(_ action: Action, guarded: Bool = true, committed: inout Int,
                              deliver: ([Spec.Output], Self) throws -> Void) throws -> DirectRunOutcome {
        guard let direct = Spec._direct, let own = direct.ownAction(action) else { return .declined }
        let members = Spec.members
        let counts = layout.memberCounts
        // A `@Linked` model at any depth runs on its own actor, through the system machine.
        guard snapshot.queues.isEmpty, layout.runners.isEmpty, counts.count == members.count else { return .declined }
        let configuration = snapshot.configuration
        var model = Spec.requesting(try Spec.load(SystemModels(members: snapshot.members, configuration: configuration)),
                                    base: 0)
        // The struct holds the collections' buffers alone while it runs, so a step changes them in place.
        let held = snapshot
        let templates = try members.indices.map { try members[$0].released(snapshot.members[$0]) }
        snapshot.members = templates
        let models = SystemModels(members: templates, configuration: configuration)
        // While the struct runs, the machine's members are empty templates. If a step throws, the machine takes the
        // struct as it stands, or the state it started from when even that cannot be stored.
        var emptied = true
        defer {
            if emptied { snapshot.members = (try? Spec.store(model, into: models)) ?? held.members }
        }
        func store() throws {
            snapshot.members = try Spec.store(model, into: models)
            emptied = false
        }
        func decline() -> DirectRunOutcome {
            snapshot = held
            emptied = false
            return .declined
        }
        let log = _AuthoredEffectLog()
        /// Runs `body` with the step's requests in `log`, and gives the outputs that leave the model.
        func step(_ body: () throws -> Bool?) throws -> (ran: Bool?, outputs: [Spec.Output]) {
            let ran = try _AuthoredEffectLog.$current.withValue(log) { try body() }
            if let failure = log.takeFailure() { throw failure }
            // The model's own outputs wait in its struct; a member's go to the model's `@Outputs` method.
            let (mark, said) = Spec._said(&model)
            let made = log.takeRequests().map { (mark: $0.requester, request: $0.output) }
                + said.map { (mark: mark, request: $0) }
            guard ran == true, !made.isEmpty else { return (ran, []) }
            guard let requests = try Spec.absorb(made, into: templates).first?.requests else { return (ran, []) }
            let routed = try Spec.route(requests, onto: [], wires: [])
            return (ran, try routed.outputs.map(Spec.output))
        }
        func flush(_ outputs: [Spec.Output]) throws {
            guard !outputs.isEmpty else { return }
            try store()
            try deliver(outputs, self)
            snapshot.members = templates
            emptied = true
        }
        // The model takes no input while one of its members can take a turn.
        var number = 0
        for (box, count) in counts.enumerated() where count > 0 {
            for turn in 1..<count + 1 {
                number += 1
                guard !layout.exempt.contains(number) else { continue }
                var probe = model
                let ready: Bool? = try _AuthoredEffectLog.$current.withValue(_AuthoredEffectLog()) {
                    try direct.turn(box, turn, &probe)
                }
                switch ready {
                case true?: return decline()
                case false?: continue
                case nil: return decline()
                }
            }
        }
        let input: (ran: Bool?, outputs: [Spec.Output])
        do {
            input = try step { try direct.perform(own, &model) }
        } catch is Refused {
            return decline()
        }
        guard input.ran == true else { return decline() }
        committed += 1
        try flush(input.outputs)
        // The inside steps, as `MachineRun.take` picks them: round robin over every turn of every member.
        var order = SystemScheduling.firstOrder(count: counts.reduce(0, +))
        var taken = 0
        func place(_ position: Int) -> (box: Int, turn: Int) {
            var rest = position
            for (box, count) in counts.enumerated() {
                if rest <= count { return (box, rest) }
                rest -= count
            }
            preconditionFailure("No member has the inside step \(position).")
        }
        // Each turn answers whether it moved: a turn that changes nothing and says nothing is no step
        // (`SystemScheduling.isMove`), and the turn itself tells so (`_authoredTurn`). So `taken` counts steps only,
        // and at the guard the system machine goes on, asking each turn on a copy, and stops the run if one can move.
        running: while true {
            for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false) {
                guard SystemScheduling.continuesRun(taken: taken, guarded: guarded) else {
                    try store()
                    return .handOver(order: order, taken: taken)
                }
                let (box, turn) = place(position)
                let taking = try step { try direct.turn(box, turn, &model) }
                switch taking.ran {
                case true?:
                    order = SystemScheduling.afterRunning(position, in: order)
                    taken += 1
                    committed += 1
                    try flush(taking.outputs)
                    guard SystemScheduling.continuesRun(taken: taken, guarded: guarded) else {
                        // Some turns taken here may have been no step: the system machine asks each turn from here.
                        try store()
                        return .handOver(order: order, taken: taken)
                    }
                    guard taking.outputs.isEmpty else {
                        (silent, checkpoint, mark) = (0, turns, nil)
                        continue running
                    }
                    silent += 1
                    if silent == checkpoint {
                        try store()
                        if snapshot.members == mark { return .handOver(order: order, taken: taken) }
                        mark = snapshot.members
                        snapshot.members = templates
                        checkpoint *= 2
                    }
                    continue running
                case false?:
                    continue
                case nil:
                    try store()
                    return .handOver(order: order, taken: taken)
                }
            }
            break
        }
        try store()
        return .finished
    }
}

extension SystemMachine {
    public mutating func _liveRunDirectly(_ action: Action, guarded: Bool, committed: inout Int,
                                          deliver: ([Spec.Output], Self) throws -> Void) throws -> _LiveDirectOutcome {
        _LiveDirectOutcome(try runDirectly(action, guarded: guarded, committed: &committed, deliver: deliver))
    }
}
