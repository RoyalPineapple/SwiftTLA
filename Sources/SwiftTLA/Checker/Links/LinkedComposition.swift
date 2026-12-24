// The checker's view of a system of linked models: one state is every model's value and every mailbox's messages. It
// runs the same in-place steps as the actors (`_LinkedModel._take` and `_apply`), on copies (only the checker copies
// a state), and asks the same rule for room (`linkAdmits`, which is `AdmissionRules.admitsBatch`). It decides
// nothing of its own: which steps exist and where their messages go is the holder's wiring, which the macro writes.

/// One mailbox of a composition: a linked member's inbox (what others send it) or outbox (its outputs and its answers
/// to awaited requests, on their way back).
struct LinkedBox: Hashable, Sendable {
    enum Side: Hashable, Sendable { case inbox, outbox }
    /// The linked member that owns the mailbox (never the top model, which has neither).
    let member: Int
    let side: Side

    static func inbox(of member: Int) -> LinkedBox { LinkedBox(member: member, side: .inbox) }
    static func outbox(of member: Int) -> LinkedBox { LinkedBox(member: member, side: .outbox) }

    /// The mailbox's place in `LinkedState.queues`.
    var index: Int { (member - 1) * 2 + (side == .outbox ? 1 : 0) }
}

/// A message on its way: the member that takes it, and the message as that member's `Input`.
struct LinkedMessage: Hashable {
    let receiver: Int
    let input: AnyHashable

    init<Input: Hashable>(to receiver: Int, _ input: Input) {
        self.receiver = receiver
        self.input = AnyHashable(input)
    }
}

/// Where one of a model's links leads, and the message each thing said there becomes. The holder's wiring.
struct LinkedPort<Said> {
    /// Nil: what leaves by this link leaves the system (the top model's outputs).
    let box: LinkedBox?
    let route: (Said) -> LinkedMessage

    /// The top model's outputs: they leave the system and are not state.
    static var leaves: LinkedPort { LinkedPort(box: nil) { _ in preconditionFailure("Nothing is routed out of the system.") } }

    static func to(_ box: LinkedBox, _ route: @escaping (Said) -> LinkedMessage) -> LinkedPort {
        LinkedPort(box: box, route: route)
    }
}

/// One model of a composition with its types erased, as the composer drives it.
struct LinkedMember {
    /// A step's result: the model's value after it, and what it said that stays in the system, each with the mailbox
    /// it goes to.
    typealias Taken = (value: AnyHashable, said: [(box: Int, message: LinkedMessage)])

    /// How a step went: refused, taken, or stopped at a false `assert`, which the checker reports at its line.
    enum Outcome {
        case refused
        case took(Taken)
        case failed(NativeMachineEvaluationError)
    }

    /// The member's role in its holder; nil for the top model.
    let role: String?
    let holder: Int?
    /// The holder's owned members, outermost first, down to the one that declares this link: empty when the holder
    /// declares it itself. An owned member is part of its holder's value, so the link's names and its record sit
    /// inside it (`p_m_receive`, `p.m`).
    let within: [String]
    let capacity: Int
    /// The name of the holder's `@Outputs(of:)` method, which takes from this member's outbox.
    let outputsHandler: String?
    let initial: AnyHashable
    /// The turns of a value of the member, in reading order: each one's name, the most it sends, and the step. They
    /// can differ from value to value (a holder of copies has turns for each copy it holds).
    let turns: (AnyHashable) -> [LinkedTurn]
    let ports: [Int?]
    let apply: (AnyHashable, AnyHashable) -> Outcome
    let sendsOfInput: (AnyHashable) -> LinkSlots
    let formal: (AnyHashable) -> TLAValue
    let inputFormal: (AnyHashable) -> TLAValue
    let inputName: (AnyHashable) -> String
    /// Whether the member takes no input while one of its turns can run (`_LinkedModel._inputsWaitForIdle`).
    let waitsForIdle: Bool

    init<Model: _LinkedModel & Hashable & TLAValueConvertible>(
        _ model: Model, role: String?, holder: Int?, within: [String] = [], capacity: Int, outputsHandler: String?,
        ports: [LinkedPort<Model._Said>]
    ) where Model._Input: Hashable & TLAValueConvertible {
        precondition(model._said.isEmpty, "A model starts with nothing said.")
        self.role = role
        self.holder = holder
        self.within = within
        self.capacity = capacity
        self.outputsHandler = outputsHandler
        initial = AnyHashable(model)
        let boxes = ports.map { $0.box?.index }
        self.ports = boxes
        func taken(_ model: inout Model, most: LinkSlots) -> Taken {
            var used: [Int: Int] = [:]
            let said = model._said.compactMap { said -> (box: Int, message: LinkedMessage)? in
                let port = Model._port(said)
                used[port, default: 0] += 1
                precondition(used[port, default: 0] <= most[port], "A step sent more than its send sites allow.")
                guard let box = boxes[port] else { return nil }
                return (box, ports[port].route(said))
            }
            model._said.removeAll()
            return (AnyHashable(model), said)
        }
        turns = { value in
            guard let model = value.base as? Model else { preconditionFailure("A member's value is of its own type.") }
            return model._turnList.map { turn in
                LinkedTurn(name: "\(turn)", sends: Model._sends(turn)) {
                    var model = model
                    let (took, failure) = _firstFailedAssert { model._take(turn) }
                    if let failure { return .failed(failure) }
                    guard took else { return .refused }
                    return .took(taken(&model, most: Model._sends(turn)))
                }
            }
        }
        apply = { value, input in
            guard var model = value.base as? Model, let input = input.base as? Model._Input else {
                preconditionFailure("A message is routed to a member of another type.")
            }
            let (took, failure) = _firstFailedAssert { model._apply(input) }
            if let failure { return .failed(failure) }
            guard took else { return .refused }
            return .took(taken(&model, most: Model._sends(input)))
        }
        func typed<Value>(_ value: AnyHashable) -> Value {
            guard let typed = value.base as? Value else { preconditionFailure("A value of a member is of its own type.") }
            return typed
        }
        sendsOfInput = { Model._sends(typed($0) as Model._Input) }
        formal = { (typed($0) as Model).tlaValue }
        inputFormal = { (typed($0) as Model._Input).tlaValue }
        inputName = { "\(typed($0) as Model._Input)" }
        waitsForIdle = Model._inputsWaitForIdle
    }
}

/// One turn of a member's value, as the composer drives it.
struct LinkedTurn {
    let name: String
    /// The most the turn sends on each of the member's links.
    let sends: LinkSlots
    /// Takes the turn on a copy of the value.
    let take: () -> LinkedMember.Outcome
}

/// A state of a composition: each member's value, and each mailbox's messages, oldest first.
struct LinkedState: Hashable {
    var values: [AnyHashable]
    var queues: [[LinkedMessage]]
}

/// Every state a composition reaches, the steps between them, and what the checker found.
struct LinkedCompositionGraph {
    struct Edge: Hashable {
        let from: Int
        let step: String
        let to: Int
    }

    var states: [LinkedState] = []
    var index: [LinkedState: Int] = [:]
    var starts: [Int] = []
    var edges: [Edge] = []
    /// A member refused the message at the front of a mailbox (`NoUnacceptedMessage`): the state and the mailbox.
    var unaccepted: [(state: Int, box: Int)] = []
    /// A mailbox holds more than its capacity (`NoQueueOverfill`).
    var overfilled: [Int] = []
    /// A mailbox holds a message and no step at all can run.
    var stuck: [Int] = []
    /// A step stopped at a false `assert`: the state, the step, and where the assert is.
    var failedAsserts: [(state: Int, step: String, reason: NativeMachineEvaluationError)] = []

    mutating func add(_ state: LinkedState) -> (index: Int, inserted: Bool) {
        if let known = index[state] { return (known, false) }
        index[state] = states.count
        states.append(state)
        return (states.count - 1, true)
    }
}

/// A top model and its linked members, each a `_LinkedModel`, wired by the holders.
struct LinkedComposition {
    /// Member 0 is the top model; the rest are linked members, each held by an earlier or later member.
    var members: [LinkedMember]
    /// The top model's inputs, as the checker tries them in every state.
    let inputs: [AnyHashable]

    init(members: [LinkedMember], inputs: [AnyHashable]) {
        self.members = members
        self.inputs = inputs
    }

    init<Top: _LinkedModel & Hashable & TLAValueConvertible>(
        _ top: Top, inputs: [Top._Input], ports: [LinkedPort<Top._Said>]
    ) where Top._Input: Hashable & TLAValueConvertible {
        members = [LinkedMember(top, role: nil, holder: nil, capacity: 0, outputsHandler: nil, ports: ports)]
        self.inputs = inputs.map { AnyHashable($0) }
    }

    /// Adds a linked member, held by `holder` (declared in its owned member `within`, when not empty), whose outbox
    /// `outputsHandler` (the declaring model's `@Outputs(of:)`) takes. Returns its number; members are numbered in the
    /// order added, from 1.
    @discardableResult
    mutating func link<Model: _LinkedModel & Hashable & TLAValueConvertible>(
        _ model: Model, role: String, heldBy holder: Int, within: [String] = [], capacity: Int = 1,
        outputsHandler: String, ports: [LinkedPort<Model._Said>]
    ) -> Int where Model._Input: Hashable & TLAValueConvertible {
        members.append(LinkedMember(model, role: role, holder: holder, within: within, capacity: capacity,
                                    outputsHandler: outputsHandler, ports: ports))
        return members.count - 1
    }

    var initial: LinkedState {
        LinkedState(values: members.map(\.initial), queues: Array(repeating: [], count: (members.count - 1) * 2))
    }

    private func capacity(of box: Int) -> Int { members[box / 2 + 1].capacity }

    // MARK: Steps

    /// The member's place in the export's names: its roles from the top, owned ones included, joined.
    private func path(of member: Int) -> [String] {
        guard let holder = members[member].holder, let role = members[member].role else { return [] }
        return declarer(of: member, holder) + [role]
    }

    /// Where the link to `member` is declared: its holder's path, then the owned members it sits in.
    private func declarer(of member: Int, _ holder: Int) -> [String] { path(of: holder) + members[member].within }

    private func label(_ path: [String], _ name: String) -> String { (path + [name]).joined(separator: "_") }

    /// Every step that can run in `state`: each turn of each member's value there, each top input, and each mailbox's
    /// front message, taken by the member it is routed to. A step runs only if each mailbox it can send to has room for
    /// the most it can send (the message it takes no longer counted). `refused` gets each mailbox whose front message
    /// its receiver refused.
    func successors(
        of state: LinkedState, refused: inout [Int], failed: inout [(step: String, reason: NativeMachineEvaluationError)]
    ) -> [(step: String, to: LinkedState)] {
        var result: [(String, LinkedState)] = []
        // The members with a turn that can run: one that waits for idle takes no input in this state.
        var busy = Set<Int>()
        for (number, member) in members.enumerated() {
            for turn in member.turns(state.values[number]) where roomy(state, member: number, sends: turn.sends, popping: nil) {
                let step = label(path(of: number), turn.name)
                switch turn.take() {
                case .refused: continue
                case .failed(let reason): failed.append((step, reason))
                case .took(let taken): result.append((step, after(state, member: number, taken, popping: nil)))
                }
                busy.insert(number)
            }
        }
        func waiting(_ member: Int) -> Bool { members[member].waitsForIdle && busy.contains(member) }
        let top = members[0]
        for input in inputs where !waiting(0) && roomy(state, member: 0, sends: top.sendsOfInput(input), popping: nil) {
            switch top.apply(state.values[0], input) {
            case .refused: continue
            case .failed(let reason): failed.append((top.inputName(input), reason))
            case .took(let taken): result.append((top.inputName(input), after(state, member: 0, taken, popping: nil)))
            }
        }
        for (box, queue) in state.queues.enumerated() {
            guard let front = queue.first, !waiting(front.receiver) else { continue }
            let receiver = members[front.receiver]
            guard roomy(state, member: front.receiver, sends: receiver.sendsOfInput(front.input), popping: box)
            else { continue }
            let owner = box / 2 + 1
            let step = box % 2 == 0
                ? label(path(of: owner), "receive")
                : label(declarer(of: owner, members[owner].holder ?? 0), members[owner].outputsHandler ?? "receive")
            switch receiver.apply(state.values[front.receiver], front.input) {
            case .refused: refused.append(box)
            case .failed(let reason): failed.append((step, reason))
            case .took(let taken): result.append((step, after(state, member: front.receiver, taken, popping: box)))
            }
        }
        return result
    }

    /// Room first: each link the step can use takes the most it can send, by the runtime's rule, link by link, with
    /// what earlier links of the same step reserved in a mailbox counted as queued (as `Mailbox.reserve` counts it).
    private func roomy(_ state: LinkedState, member: Int, sends: LinkSlots, popping: Int?) -> Bool {
        if sends.sendsNothing { return true }
        var reserved: [Int: Int] = [:]
        for (port, box) in members[member].ports.enumerated() where sends[port] > 0 {
            guard let box else { continue }
            let before = state.queues[box].count - (box == popping ? 1 : 0) + reserved[box, default: 0]
            guard linkAdmits(before: before, after: before + sends[port], capacity: capacity(of: box)) else { return false }
            reserved[box, default: 0] += sends[port]
        }
        return true
    }

    private func after(_ state: LinkedState, member: Int, _ taken: LinkedMember.Taken, popping: Int?) -> LinkedState {
        var next = state
        next.values[member] = taken.value
        if let popping { next.queues[popping].removeFirst() }
        for (box, message) in taken.said { next.queues[box].append(message) }
        return next
    }

    // MARK: Search

    /// Every state reachable from the start, breadth first, with the findings.
    func explore(maximumStates: Int = 1_000_000) -> LinkedCompositionGraph {
        var graph = LinkedCompositionGraph()
        var frontier = [graph.add(initial).index]
        graph.starts = frontier
        var head = 0
        while head < frontier.count, graph.states.count <= maximumStates {
            let from = frontier[head]
            head += 1
            let state = graph.states[from]
            var refused: [Int] = []
            var failed: [(step: String, reason: NativeMachineEvaluationError)] = []
            let next = successors(of: state, refused: &refused, failed: &failed)
            for box in refused { graph.unaccepted.append((from, box)) }
            for (step, reason) in failed { graph.failedAsserts.append((from, step, reason)) }
            if state.queues.enumerated().contains(where: { $0.element.count > capacity(of: $0.offset) }) {
                graph.overfilled.append(from)
            }
            if next.isEmpty && failed.isEmpty && state.queues.contains(where: { !$0.isEmpty }) { graph.stuck.append(from) }
            for (step, to) in next {
                let (index, inserted) = graph.add(to)
                graph.edges.append(.init(from: from, step: step, to: index))
                if inserted { frontier.append(index) }
            }
        }
        return graph
    }

    // MARK: Formal value

    /// The state in the export's layout: the top model's fields, and for each linked member its record and its
    /// inbox and outbox, as variables beside its holder's fields (in the holder's record, for a nested holder, and in
    /// the owned member's record, for a link an owned member declares).
    func formal(_ state: LinkedState) -> TLARecord {
        TLARecord(fields(of: 0, in: state))
    }

    private func fields(of member: Int, in state: LinkedState) -> [TLARecord.Field] {
        guard case .record(let own) = members[member].formal(state.values[member]) else {
            preconditionFailure("A model's formal value is a record.")
        }
        func queue(_ box: LinkedBox) -> TLAValue {
            .tuple(state.queues[box.index].map { members[$0.receiver].inputFormal($0.input) })
        }
        var result = own.fields
        for (child, linked) in members.enumerated() where linked.holder == member {
            guard let role = linked.role else { continue }
            Self.insert([
                .init(role, .record(TLARecord(fields(of: child, in: state)))),
                .init(role + "_inbox", queue(.inbox(of: child))),
                .init(role + "_outbox", queue(.outbox(of: child)))
            ], into: &result, within: linked.within[...])
        }
        return result
    }

    /// Adds `added` to `fields`, or to the record of the owned member `within` names, level by level.
    private static func insert(_ added: [TLARecord.Field], into fields: inout [TLARecord.Field], within: ArraySlice<String>) {
        guard let owned = within.first else { return fields.append(contentsOf: added) }
        guard let at = fields.firstIndex(where: { $0.name == owned }), case .record(let record) = fields[at].value else {
            preconditionFailure("An owned member's formal value is a record field of its holder's.")
        }
        var inner = record.fields
        insert(added, into: &inner, within: within.dropFirst())
        fields[at] = .init(owned, .record(TLARecord(inner)))
    }
}
