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
    /// A message for a copy, as its holder said it: which copy. The composer numbers the copy (`receiver`) once it has
    /// it, and the message it stores names none.
    let copy: LinkedCopyAddress?
    /// Not a message: the holder removed the copy `copy` (`$ms.removeValue(forKey:)`), and its mailboxes go with it.
    let removes: Bool

    init<Input: Hashable>(to receiver: Int, _ input: Input) {
        self.receiver = receiver
        self.input = AnyHashable(input)
        copy = nil
        removes = false
    }

    /// A message for copy `id` of the holder's copies link `family`.
    init<Input: Hashable>(toCopy id: AnyHashable, of family: Int, _ input: Input) {
        receiver = -1
        self.input = AnyHashable(input)
        copy = LinkedCopyAddress(family: family, id: id)
        removes = false
    }

    /// The removal of copy `id` of the holder's copies link `family`, in its place among what the step said: a
    /// message sent to the copy before it leaves with it, and one sent after goes to the copy inserted again.
    init(removing id: AnyHashable, of family: Int) {
        receiver = -1
        input = AnyHashable(id)
        copy = LinkedCopyAddress(family: family, id: id)
        removes = true
    }

    /// The message for copy `receiver`.
    func delivered(to receiver: Int) -> LinkedMessage { LinkedMessage(to: receiver, input) }
}

/// Where a link leads: out of the system, to one mailbox, or to the inbox of the copy each message names.
enum LinkedLead: Equatable {
    case leaves
    case box(Int)
    case copies
}

/// Where one of a model's links leads, and the message each thing said there becomes. The holder's wiring.
struct LinkedPort<Said> {
    let lead: LinkedLead
    let route: (Said) -> LinkedMessage

    /// Nil: the link does not lead to one mailbox.
    var box: LinkedBox? {
        guard case .box(let index) = lead else { return nil }
        return LinkedBox(member: index / 2 + 1, side: index % 2 == 0 ? .inbox : .outbox)
    }

    init(box: LinkedBox?, route: @escaping (Said) -> LinkedMessage) {
        lead = box.map { .box($0.index) } ?? .leaves
        self.route = route
    }

    private init(lead: LinkedLead, route: @escaping (Said) -> LinkedMessage) {
        self.lead = lead
        self.route = route
    }

    /// The top model's outputs: they leave the system and are not state.
    static var leaves: LinkedPort { LinkedPort(box: nil) { _ in preconditionFailure("Nothing is routed out of the system.") } }

    static func to(_ box: LinkedBox, _ route: @escaping (Said) -> LinkedMessage) -> LinkedPort {
        LinkedPort(box: box, route: route)
    }

    /// A link to the copies of the holder's copies link `family`: `route` names the copy and its message
    /// (`LinkedMessage(toCopy:of:_:)`).
    static func toCopies(_ route: @escaping (Said) -> LinkedMessage) -> LinkedPort {
        LinkedPort(lead: .copies, route: route)
    }
}

/// One model of a composition with its types erased, as the composer drives it.
struct LinkedMember {
    /// A step's result: the model's value after it, and what it said that stays in the system, each with the mailbox
    /// it goes to (nil: the inbox of the copy the message names).
    typealias Taken = (value: AnyHashable, said: [(box: Int?, message: LinkedMessage)])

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
    let ports: [LinkedLead]
    let apply: (AnyHashable, AnyHashable) -> Taken?
    let sendsOfInput: (AnyHashable) -> LinkSlots
    /// The fairness conditions a step of the member falls under, given the member's number. Nil: the member's fairness
    /// can't be read yet (`_LinkedComposable._linkedFairness`).
    var fairnessOf: ((LinkedStep, Int) -> [LinkedFairnessCondition])?
    let formal: (AnyHashable) -> TLAValue
    let inputFormal: (AnyHashable) -> TLAValue
    let inputName: (AnyHashable) -> String
    /// The member's type, which names the top model's claims (`LinkedComposition.claims`).
    var typeName = ""
    /// The member's own claims, in declaration order (`_LinkedComposable._linkedClaims`).
    var claims: [LinkedMemberClaim] = []
    /// Whether every process of a value of the member has finished (`_LinkedComposable._finished`).
    var finished: (AnyHashable) -> Bool = { _ in true }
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
        self.ports = ports.map(\.lead)
        func taken(_ model: inout Model, most: LinkSlots) -> Taken {
            let said = LinkedMember.routed(model._said, ports: ports, port: Model._port, most: most)
            model._said.removeAll()
            return (AnyHashable(model), said)
        }
        turns = { value in
            guard let model = value.base as? Model else { preconditionFailure("A member's value is of its own type.") }
            return model._turnList.map { turn in
                LinkedTurn(name: "\(turn)", sends: Model._sends(turn), fairness: .turn(turn)) {
                    var model = model
                    guard model._take(turn) else { return nil }
                    return taken(&model, most: Model._sends(turn))
                }
            }
        }
        apply = { value, input in
            guard var model = value.base as? Model, let input = input.base as? Model._Input else {
                preconditionFailure("A message is routed to a member of another type.")
            }
            guard model._apply(input) else { return nil }
            return taken(&model, most: Model._sends(input))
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
    /// The turn, as the member's fairness reads it.
    let fairness: LinkedStep
    /// Takes the turn on a copy of the value. Nil: the turn can't run.
    let take: () -> LinkedMember.Taken?
}

/// A step of a member, with its types erased: a turn, or a stored input; or, for its fairness, every step (the whole
/// next step, `@Fair` on the model).
enum LinkedStep {
    case turn(Any)
    case input(AnyHashable)
    case whole
}

/// A step of a composition: its name as the export writes it, where it leads, and the fairness conditions it falls
/// under.
package struct LinkedMove {
    package let step: String
    package let to: LinkedState
    package let fairness: [LinkedFairnessCondition]
}

/// A state of a composition: each member's value, and each mailbox's messages, oldest first.
package struct LinkedState: Hashable {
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

    mutating func add(_ state: LinkedState) -> (index: Int, inserted: Bool) {
        if let known = index[state] { return (known, false) }
        index[state] = states.count
        states.append(state)
        return (states.count - 1, true)
    }
}

/// A top model and its linked members, each a `_LinkedModel`, wired by the holders.
struct LinkedComposition {
    /// Member 0 is the top model; the rest are linked members, each held by an earlier or later member. Copies are
    /// numbered after them, as the search first meets each (`copies`).
    var members: [LinkedMember]
    /// The top model's inputs, as the checker tries them in every state.
    let inputs: [AnyHashable]
    /// The holders' copies links, numbered in the order declared, and the copies met so far.
    var families: [LinkedCopyFamily] = []
    let copies = LinkedCopyNumbering()

    /// Whether every member's fairness marks can be read: without them, no temporal claim is judged.
    var fairnessReadable: Bool { members.allSatisfy { $0.fairnessOf != nil } }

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
        var state = LinkedState(values: members.map(\.initial), queues: Array(repeating: [], count: (members.count - 1) * 2))
        for holder in members.indices { startCopies(of: holder, in: &state) }
        return state
    }

    /// Member `number`: a linked member, or a copy.
    func member(_ number: Int) -> LinkedMember {
        number < members.count ? members[number] : copies.members[number - members.count]
    }

    private func capacity(of box: Int) -> Int { member(box / 2 + 1).capacity }

    // MARK: Steps

    /// The member's place in the export's names: its roles from the top, owned ones included, joined.
    private func path(of number: Int) -> [String] {
        guard let holder = member(number).holder, let role = member(number).role else { return [] }
        return declarer(of: number, holder) + [role]
    }

    /// Where the link to `member` is declared: its holder's path, then the owned members it sits in.
    private func declarer(of number: Int, _ holder: Int) -> [String] { path(of: holder) + member(number).within }

    private func label(_ path: [String], _ name: String) -> String { (path + [name]).joined(separator: "_") }

    /// Every step that can run in `state`: each turn of each member's value there, each top input, and each mailbox's
    /// front message, taken by the member it is routed to. A step runs only if each mailbox it can send to has room for
    /// the most it can send (the message it takes no longer counted). `refused` gets each mailbox whose front message
    /// its receiver refused.
    func successors(of state: LinkedState, refused: inout [Int]) -> [(step: String, to: LinkedState)] {
        moves(of: state, refused: &refused).map { ($0.step, $0.to) }
    }

    /// `successors(of:refused:)`, each step with the member that takes it and the fairness conditions it falls under,
    /// as the TLA+ export promises them: the top model's whole next step covers every step; a turn falls under its
    /// member's marks, an input from outside under the top model's; a delivery under its mailbox's own condition only,
    /// since the export promises each mailbox's delivery and not the receiver's mark on the action it takes. A
    /// member's own whole next step promises nothing in its holder's composition.
    func moves(of state: LinkedState, refused: inout [Int]) -> [LinkedMove] {
        var result: [LinkedMove] = []
        let whole = member(0).fairnessOf?(.whole, 0) ?? []
        func fairness(_ step: LinkedStep, of number: Int) -> [LinkedFairnessCondition] {
            (member(number).fairnessOf?(step, number) ?? []) + whole
        }
        // The members with a turn that can run: one that waits for idle takes no input in this state.
        var busy = Set<Int>()
        for number in state.values.indices where state.values[number] != LinkedCopyNumbering.absent {
            for turn in member(number).turns(state.values[number]) {
                guard roomy(state, member: number, sends: turn.sends, popping: nil), let taken = turn.take(),
                      let next = after(state, member: number, taken, popping: nil) else { continue }
                busy.insert(number)
                result.append(LinkedMove(step: label(path(of: number), turn.name), to: next,
                                         fairness: fairness(turn.fairness, of: number)))
            }
        }
        func waiting(_ number: Int) -> Bool { member(number).waitsForIdle && busy.contains(number) }
        let top = members[0]
        for input in inputs where !waiting(0) {
            guard roomy(state, member: 0, sends: top.sendsOfInput(input), popping: nil),
                  let taken = top.apply(state.values[0], input),
                  let next = after(state, member: 0, taken, popping: nil) else { continue }
            result.append(LinkedMove(step: top.inputName(input), to: next, fairness: fairness(.input(input), of: 0)))
        }
        for (box, queue) in state.queues.enumerated() {
            guard let front = queue.first, !waiting(front.receiver) else { continue }
            let receiver = member(front.receiver)
            guard roomy(state, member: front.receiver, sends: receiver.sendsOfInput(front.input), popping: box)
            else { continue }
            guard let taken = receiver.apply(state.values[front.receiver], front.input) else {
                refused.append(box)
                continue
            }
            guard let next = after(state, member: front.receiver, taken, popping: box) else { continue }
            let owner = box / 2 + 1
            let step = box % 2 == 0
                ? label(path(of: owner), "receive")
                : label(declarer(of: owner, member(owner).holder ?? 0), member(owner).outputsHandler ?? "receive")
            result.append(LinkedMove(step: step, to: next, fairness: [.delivery(box: box, name: step)] + whole))
        }
        return result
    }

    /// Room first: each link the step can use takes the most it can send, by the runtime's rule, link by link, with
    /// what earlier links of the same step reserved in a mailbox counted as queued (as `Mailbox.reserve` counts it).
    private func roomy(_ state: LinkedState, member: Int, sends: LinkSlots, popping: Int?) -> Bool {
        if sends.sendsNothing { return true }
        var reserved: [Int: Int] = [:]
        for (port, lead) in self.member(member).ports.enumerated() where sends[port] > 0 {
            // A send to a copy waits for room in the inbox of the copy it names, once the step has named it (`after`).
            guard case .box(let box) = lead else { continue }
            let before = state.queues[box].count - (box == popping ? 1 : 0) + reserved[box, default: 0]
            guard linkAdmits(before: before, after: before + sends[port], capacity: capacity(of: box)) else { return false }
            reserved[box, default: 0] += sends[port]
        }
        return true
    }

    /// The state after the step: the member's new value, the copies it started, the message it took removed, and what
    /// it said put. Nil: a send to a copy finds no room in its inbox, by the same rule as `roomy`, so the step can't
    /// run.
    private func after(_ state: LinkedState, member: Int, _ taken: LinkedMember.Taken, popping: Int?) -> LinkedState? {
        var next = state
        next.values[member] = taken.value
        if let popping { next.queues[popping].removeFirst() }
        var toCopies: [Int: Int] = [:]
        for (box, message) in taken.said {
            if let box {
                next.queues[box].append(message)
                continue
            }
            guard let address = message.copy else { preconditionFailure("A send to a copy names its copy.") }
            if message.removes {
                // The copy leaves with its mailboxes. Inserted again in this step, it starts fresh (`startCopies`).
                guard let copy = copies.number(address), copy < next.values.count,
                      next.values[copy] != LinkedCopyNumbering.absent else { continue }
                next.values[copy] = LinkedCopyNumbering.absent
                let inbox = LinkedBox.inbox(of: copy).index
                next.queues[inbox] = []
                next.queues[inbox + 1] = []
                toCopies[inbox] = nil
                continue
            }
            // A copy the step inserted starts before the step's first send to it.
            startCopies(of: member, in: &next)
            guard let copy = copies.number(address), copy < next.values.count,
                  next.values[copy] != LinkedCopyNumbering.absent else {
                preconditionFailure("A holder sent to a copy it does not hold.")
            }
            let inbox = LinkedBox.inbox(of: copy).index
            toCopies[inbox, default: 0] += 1
            next.queues[inbox].append(message.delivered(to: copy))
        }
        startCopies(of: member, in: &next)
        for (inbox, sent) in toCopies {
            let before = next.queues[inbox].count - sent
            guard linkAdmits(before: before, after: before + sent, capacity: capacity(of: inbox)) else { return nil }
        }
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
            let next = successors(of: state, refused: &refused)
            for box in refused { graph.unaccepted.append((from, box)) }
            if state.queues.enumerated().contains(where: { $0.element.count > capacity(of: $0.offset) }) {
                graph.overfilled.append(from)
            }
            if next.isEmpty && state.queues.contains(where: { !$0.isEmpty }) { graph.stuck.append(from) }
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
        guard case .record(let own) = self.member(member).formal(state.values[member]) else {
            preconditionFailure("A model's formal value is a record.")
        }
        func queue(_ box: LinkedBox) -> TLAValue {
            .tuple(state.queues[box.index].map { self.member($0.receiver).inputFormal($0.input) })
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
        for (number, family) in families.enumerated() where family.holder == member {
            // Each copy's record and mailboxes, as functions of its id over the copies the holder holds now.
            let held = copies.held(of: number, in: state)
            func function(_ value: (Int) -> TLAValue) -> TLAValue {
                held.isEmpty ? .tuple([]) : .function(Dictionary(uniqueKeysWithValues: held.map { (family.formalID($0.id), value($0.copy)) }))
            }
            Self.insert([
                .init(family.role, function { .record(TLARecord(fields(of: $0, in: state))) }),
                .init(family.role + "_inbox", function { queue(.inbox(of: $0)) }),
                .init(family.role + "_outbox", function { queue(.outbox(of: $0)) })
            ], into: &result, within: family.within[...])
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
