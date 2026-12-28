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
    /// Whether the member's steps may send more than `_sends` counts: its owned members' sends on their own links,
    /// which the composer counts once they are made (`LinkedComposition.after`).
    let sendsUncounted: Bool
    let capacity: Int
    /// The name of the holder's `@Outputs(of:)` method, which takes from this member's outbox.
    let outputsHandler: String?
    let initial: AnyHashable
    /// The turns of a value of the member, in reading order: each one's name, the most it sends, and the step. They
    /// can differ from value to value (a holder of copies has turns for each copy it holds).
    let turns: (AnyHashable) -> [LinkedTurn]
    let ports: [LinkedLead]
    /// Every outcome of the input on the value, one for each pick of its `#oneOf`s; empty when it is refused.
    let apply: (AnyHashable, AnyHashable) -> [Outcome]
    let sendsOfInput: (AnyHashable) -> LinkSlots
    /// The fairness conditions a step of the member falls under, given the member's number. Nil: the member's fairness
    /// can't be read yet (`_LinkedComposable._linkedFairness`).
    var fairnessOf: ((LinkedStep, Int) -> [LinkedFairnessCondition])?
    let formal: (AnyHashable) -> TLAValue
    let inputFormal: (AnyHashable) -> TLAValue
    let inputName: (AnyHashable) -> String
    init<Model: _LinkedModel & Hashable & TLAValueConvertible>(
        _ model: Model, role: String?, holder: Int?, within: [String] = [], capacity: Int, outputsHandler: String?,
        ports: [LinkedPort<Model._Said>]
    ) where Model._Input: Hashable & TLAValueConvertible {
        precondition(model._said.isEmpty, "A model starts with nothing said.")
        self.role = role
        self.holder = holder
        self.within = within
        sendsUncounted = false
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
                LinkedTurn(name: "\(turn)", sends: Model._sends(turn), fairness: .turn(turn),
                           holdsActions: Model._holdsActions(turn)) {
                    everyPick { () -> Outcome? in
                        var model = model
                        let (took, failure) = _firstFailedAssert { model._take(turn) }
                        if let failure { return .failed(failure) }
                        guard took else { return nil }
                        return .took(taken(&model, most: Model._sends(turn)))
                    }
                }
            }
        }
        apply = { value, input in
            guard let model = value.base as? Model, let input = input.base as? Model._Input else {
                preconditionFailure("A message is routed to a member of another type.")
            }
            return everyPick { () -> Outcome? in
                var model = model
                let (took, failure) = _firstFailedAssert { model._apply(input) }
                if let failure { return .failed(failure) }
                guard took else { return nil }
                return .took(taken(&model, most: Model._sends(input)))
            }
        }
        func typed<Value>(_ value: AnyHashable) -> Value {
            guard let typed = value.base as? Value else { preconditionFailure("A value of a member is of its own type.") }
            return typed
        }
        sendsOfInput = { Model._sends(typed($0) as Model._Input) }
        formal = { (typed($0) as Model).tlaValue }
        inputFormal = { (typed($0) as Model._Input).tlaValue }
        inputName = { "\(typed($0) as Model._Input)" }
    }
}

/// One turn of a member's value, as the composer drives it.
struct LinkedTurn {
    let name: String
    /// The most the turn sends on each of the member's links.
    let sends: LinkSlots
    /// The turn, as the member's fairness reads it.
    let fairness: LinkedStep
    /// Whether the member takes no action while the turn can run (`_LinkedModel._holdsActions`).
    let holdsActions: Bool
    /// Takes the turn on a copy of the value, once for each pick of its `#oneOf`s. Empty: the turn can't run.
    let take: () -> [LinkedMember.Outcome]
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
package struct LinkedMove: Hashable {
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
    /// A step that could run whose messages SwiftTLA can't count (`LinkSlots.uncountable`): the state and the step.
    /// The graph past it is unknown, so a check with any is undecided, never passed.
    var uncountable: [(state: Int, step: String)] = []
    /// A mailbox holds more than its capacity (`NoQueueOverfill`).
    var overfilled: [Int] = []
    /// A mailbox holds a message and no step at all can run.
    var stuck: [Int] = []
    /// A step stopped at a false `assert`: the state, the step, and where the assert is.
    var failedAsserts: [(state: Int, step: String, reason: NativeMachineEvaluationError)] = []
}

/// A raw graph observation for comparing the composer's steps to TLC and to recorded runs.
/// Include every start and move, even at a claim failure or outside a check's constraints.
struct LinkedGraphObservation: ComposedSide {
    let composition: LinkedComposition
    var graph = LinkedCompositionGraph()
    var expanded = 0

    let starts: [LinkedState]

    init(composition: LinkedComposition, starts: [LinkedState]? = nil) {
        self.composition = composition
        self.starts = starts ?? [composition.initial]
    }

    func key(of state: LinkedState, atLevel level: Int) -> LinkedState { state }
    func same(_ one: LinkedState, _ other: LinkedState) -> Bool { one == other }
    func constraintHolds(at state: LinkedState) -> Bool { true }
    func permitted(from source: LinkedState, to target: LinkedState) -> Bool { true }
    func stopped(_ state: LinkedState, hasMove: Bool) -> Bool { false }
    var invariants: [Never] { [] }
    var goals: [Never] { [] }
    func broken(at state: LinkedState, atLevel level: Int) -> [Never] { [] }
    func met(at state: LinkedState) -> Set<Never> { [] }

    func moves(from state: LinkedState) -> [(move: String, to: LinkedState)] {
        var refused: [Int] = []
        return composition.successors(of: state, refused: &refused).map { ($0.step, $0.to) }
    }

    mutating func expand(from state: LinkedState) -> [(move: String, to: LinkedState)] {
        // The retained graph has one row per expansion, in the order the Checker asked for them.
        let source = expanded
        expanded += 1
        var refused: [Int] = []
        var uncountable: [String] = []
        var failed: [(step: String, reason: NativeMachineEvaluationError)] = []
        let next = composition.successors(of: state, refused: &refused, uncountable: &uncountable, failed: &failed)
        for box in refused { graph.unaccepted.append((source, box)) }
        for step in uncountable { graph.uncountable.append((source, step)) }
        for (step, reason) in failed { graph.failedAsserts.append((source, step, reason)) }
        if composition.overfilled(state) { graph.overfilled.append(source) }
        if next.isEmpty && failed.isEmpty && state.queues.contains(where: { !$0.isEmpty }) { graph.stuck.append(source) }
        return next.map { ($0.step, $0.to) }
    }
}

/// A top model and its linked members, each a `_LinkedModel`, wired by the holders.
struct LinkedComposition {
    /// Member 0 is the top model; the rest are linked members, each held by an earlier or later member. Copies are
    /// numbered after them, as the search first meets each (`copies`).
    var members: [LinkedMember]
    /// The top model's inputs, as the checker tries them in every state.
    let inputs: [AnyHashable]
    /// Every call site that awaits an answer, numbered as the routes of the system's return addresses.
    var callers: [LinkedCaller] = []
    /// While the composer adds the links of a holder's owned member: that member's role (`_LinkWiring.owned`).
    var within: [String] = []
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

    var initial: LinkedState { initial(values: members.map(\.initial)) }

    /// Every start numbers its copies in this composition's shared address space.
    func initial(values: [AnyHashable]) -> LinkedState {
        var state = LinkedState(values: values, queues: Array(repeating: [], count: (members.count - 1) * 2))
        for holder in members.indices { startCopies(of: holder, in: &state) }
        return state
    }

    /// Member `number`: a linked member, or a copy.
    func member(_ number: Int) -> LinkedMember {
        number < members.count ? members[number] : copies.members[number - members.count]
    }

    private func capacity(of box: Int) -> Int { member(box / 2 + 1).capacity }

    func overfilled(_ state: LinkedState) -> Bool {
        state.queues.enumerated().contains { $0.element.count > capacity(of: $0.offset) }
    }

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
        var uncountable: [String] = []
        var failed: [(step: String, reason: NativeMachineEvaluationError)] = []
        return successors(of: state, refused: &refused, uncountable: &uncountable, failed: &failed)
    }

    /// As `successors(of:refused:)`; `uncountable` gets each step that could run but whose messages SwiftTLA can't
    /// count (`LinkSlots.uncountable`): the check can't say what follows it, so it is undecided there. `failed` gets
    /// each step stopped at a false `assert`.
    func successors(
        of state: LinkedState, refused: inout [Int], uncountable: inout [String],
        failed: inout [(step: String, reason: NativeMachineEvaluationError)]
    ) -> [(step: String, to: LinkedState)] {
        moves(of: state, refused: &refused, uncountable: &uncountable, failed: &failed).map { ($0.step, $0.to) }
    }

    /// `successors(of:refused:)`, each step with the member that takes it and the fairness conditions it falls under,
    /// as the TLA+ export promises them: the top model's whole next step covers every step; a turn falls under its
    /// member's marks, an input from outside under the top model's; a delivery under its mailbox's own condition only,
    /// since the export promises each mailbox's delivery and not the receiver's mark on the action it takes. A
    /// member's own whole next step promises nothing in its holder's composition.
    func moves(
        of state: LinkedState, refused: inout [Int], uncountable: inout [String],
        failed: inout [(step: String, reason: NativeMachineEvaluationError)]
    ) -> [LinkedMove] {
        var result: [LinkedMove] = []
        let whole = member(0).fairnessOf?(.whole, 0) ?? []
        func fairness(_ step: LinkedStep, of number: Int) -> [LinkedFairnessCondition] {
            (member(number).fairnessOf?(step, number) ?? []) + whole
        }
        // The members with a turn that holds back their actions (an owned member's) that can run: they take no action
        // in this state. A message for the holder's `@Outputs(of:)` method or an awaited answer still arrives.
        var busy = Set<Int>()
        for number in state.values.indices where state.values[number] != LinkedCopyNumbering.absent {
            for turn in member(number).turns(state.values[number]) {
                guard roomy(state, member: number, sends: turn.sends, popping: nil) else {
                    if asksUncountableRoom(state, member: number, sends: turn.sends) {
                        uncountable.append(label(path(of: number), turn.name))
                    }
                    continue
                }
                let step = label(path(of: number), turn.name)
                let outcomes = turn.take()
                guard !outcomes.isEmpty else { continue }
                for outcome in outcomes {
                    switch outcome {
                    case .refused: continue
                    case .failed(let reason): failed.append((step, reason))
                    case .took(let taken):
                        guard let next = after(state, member: number, taken, popping: nil) else { continue }
                        result.append(LinkedMove(step: step, to: next, fairness: fairness(turn.fairness, of: number)))
                    }
                }
                if turn.holdsActions { busy.insert(number) }
            }
        }
        let top = members[0]
        for input in inputs where !busy.contains(0) {
            guard roomy(state, member: 0, sends: top.sendsOfInput(input), popping: nil) else {
                if asksUncountableRoom(state, member: 0, sends: top.sendsOfInput(input)) {
                    uncountable.append(top.inputName(input))
                }
                continue
            }
            for outcome in top.apply(state.values[0], input) {
                switch outcome {
                case .refused: continue
                case .failed(let reason): failed.append((top.inputName(input), reason))
                case .took(let taken):
                    guard let next = after(state, member: 0, taken, popping: nil) else { continue }
                    result.append(LinkedMove(step: top.inputName(input), to: next, fairness: fairness(.input(input), of: 0)))
                }
            }
        }
        for (box, queue) in state.queues.enumerated() {
            // An even mailbox is an inbox, whose messages are the receiver's actions.
            guard let front = queue.first, box % 2 == 1 || !busy.contains(front.receiver) else { continue }
            // An answer to a removed copy leaves the outbox for no one.
            if let answer = front.input.base as? LinkedAnswer, answer.retired {
                var next = state
                next.queues[box].removeFirst()
                let step = label(path(of: box / 2 + 1), "drop")
                result.append(LinkedMove(step: step, to: next, fairness: [.delivery(box: box, name: step)] + whole))
                continue
            }
            let receiver = member(front.receiver)
            guard roomy(state, member: front.receiver, sends: receiver.sendsOfInput(front.input), popping: box) else {
                if asksUncountableRoom(state, member: front.receiver, sends: receiver.sendsOfInput(front.input)) {
                    uncountable.append(label(path(of: front.receiver), "receive"))
                }
                continue
            }
            let outcomes = receiver.apply(state.values[front.receiver], front.input)
            guard !outcomes.isEmpty else {
                refused.append(box)
                continue
            }
            let owner = box / 2 + 1
            let step = box % 2 == 0
                ? label(path(of: owner), "receive")
                : label(declarer(of: owner, member(owner).holder ?? 0), member(owner).outputsHandler ?? "receive")
            for outcome in outcomes {
                switch outcome {
                case .refused: continue
                case .failed(let reason): failed.append((step, reason))
                case .took(let taken):
                    guard let next = after(state, member: front.receiver, taken, popping: box) else { continue }
                    result.append(LinkedMove(step: step, to: next, fairness: [.delivery(box: box, name: step)] + whole))
                }
            }
        }
        return result
    }

    /// Whether the step, which found no room, could put on a mailbox more than SwiftTLA can count
    /// (`LinkSlots.uncountable`): it would wait forever. An empty mailbox takes any batch, and a port that leaves the
    /// system (the top's outputs) is never asked for room.
    private func asksUncountableRoom(_ state: LinkedState, member: Int, sends: LinkSlots) -> Bool {
        if sends.counted { return false }
        for (port, lead) in self.member(member).ports.enumerated() where sends[port] >= LinkSlots.uncountable {
            if case .box = lead { return true }
        }
        return false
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
                let span = copies.spans[copy] ?? 1
                retireCalls(of: copy ..< copy + span, in: &next)
                // With the members it links, and theirs.
                for gone in copy ..< copy + span {
                    next.values[gone] = LinkedCopyNumbering.absent
                    let inbox = LinkedBox.inbox(of: gone).index
                    next.queues[inbox] = []
                    next.queues[inbox + 1] = []
                    toCopies[inbox] = nil
                }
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
        // A member whose owned members send on their own links: every mailbox it put to takes what it sent, by the
        // same rule.
        if self.member(member).sendsUncounted {
            for (box, _) in taken.said {
                guard let box, toCopies[box] == nil else { continue }
                toCopies[box] = taken.said.filter { $0.box == box }.count
            }
        }
        for (inbox, sent) in toCopies {
            let before = next.queues[inbox].count - sent
            guard linkAdmits(before: before, after: before + sent, capacity: capacity(of: inbox)) else { return nil }
        }
        return next
    }

    /// Marks retired every call that the members `gone` (a removed copy and the members it links) await, in every
    /// mailbox: a request still waiting, and an answer on its way back. The export retires them the same way.
    private func retireCalls(of gone: Range<Int>, in state: inout LinkedState) {
        for box in state.queues.indices where !gone.contains(box / 2 + 1) {
            for (index, message) in state.queues[box].enumerated() {
                if var request = message.input.base as? LinkedRequest, gone.contains(request.caller), !request.retired {
                    request.retired = true
                    state.queues[box][index] = LinkedMessage(to: message.receiver, request)
                } else if var answer = message.input.base as? LinkedAnswer, gone.contains(message.receiver),
                          !answer.retired {
                    answer.retired = true
                    state.queues[box][index] = LinkedMessage(to: message.receiver, answer)
                }
            }
        }
    }

    // MARK: Search

    /// The composer's complete labelled graph. A partial search cannot serve as a comparison or replay oracle.
    func explore(maximumStates: Int = 1_000_000) throws -> LinkedCompositionGraph {
        guard maximumStates > 0 else { throw ExplorationError.invalidStateLimit(maximumStates) }
        let run = try ComposedCheck(LinkedGraphObservation(composition: self), budget: maximumStates)
        guard let report = run.goals else { throw ComposedRefusal(action: "incomplete linked graph") }
        guard report.searchedAll else { throw ExplorationError.stateLimitExceeded(maximumStates) }
        let retained = run.exploredGraph
        guard retained.count == run.stored.count, retained.count == run.side.expanded,
              retained.targets.count == run.moves.count else {
            throw ComposedRefusal(action: "misaligned linked graph")
        }
        // Checker numbers states from one. The graph fixtures address states by array index.
        var graph = run.side.graph
        graph.states = run.stored
        graph.index = run.keys.mapValues { $0 - 1 }
        graph.starts = retained.initial.map { $0 - 1 }
        for source in 0..<retained.count {
            for edge in retained.offsets[source]..<retained.offsets[source + 1] {
                graph.edges.append(.init(from: source, step: run.moves[edge], to: retained.targets[edge] - 1))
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
        // The members it links: declared ones, and, for a copy, those its copy links. A copy itself is written by its
        // family below.
        for child in 0 ..< members.count + copies.members.count where self.member(child).holder == member {
            let linked = self.member(child)
            guard let role = linked.role, !copies.isCopy(child) else { continue }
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

extension LinkedComposition {
    /// The macro fixes the routes by declaration. Verify their numbering and the types behind the erased values
    /// before the first start's closures read another start.
    fileprivate func sharesWiring(with other: Self) -> Bool {
        guard inputs == other.inputs, callers == other.callers, members.count == other.members.count,
              families.count == other.families.count else { return false }
        for (one, two) in zip(members, other.members) {
            guard type(of: one.initial.base) == type(of: two.initial.base), one.role == two.role, one.holder == two.holder,
                  one.within == two.within, one.ports == two.ports, one.capacity == two.capacity,
                  one.outputsHandler == two.outputsHandler else { return false }
        }
        return zip(families, other.families).allSatisfy { one, two in
            one.role == two.role && one.holder == two.holder && one.within == two.within
                && one.capacity == two.capacity && one.outputsHandler == two.outputsHandler
        }
    }
}

extension LinkedGraphObservation {
    /// Each `#anyOf` choice supplies a complete value, including linked members. Keep a single set of routes and
    /// copy numbers for the search. Read the other starts' values through their declarations in the same order.
    fileprivate init?<Top: _LinkedComposable, Machine: StateMachine>(
        checking top: Top, from machines: [Machine]
    ) throws {
        func wired(_ model: Top) throws -> LinkedComposition? {
            var inputs: [Top._Input] = []
            try model._visitLinkedInputs { inputs.append($0) }
            return LinkedComposition(composing: model, inputs: inputs)
        }
        guard let composition = try wired(top) else { return nil }
        var initial = [composition.initial]
        for machine in machines.dropFirst() {
            guard machine.hasSameConfiguration(as: machines[0]) else { throw ExplorationError.configurationMismatch }
            guard let member = machine as? any SystemMemberMachine,
                  let model = try member._systemModel() as? Top, let other = try wired(model) else { return nil }
            guard composition.sharesWiring(with: other) else {
                throw ComposedRefusal(action: "initial states with different wiring or input domains")
            }
            initial.append(composition.initial(values: other.members.map(\.initial)))
        }
        self.init(composition: composition, starts: initial)
    }

    /// A model without members, from each of its initial values.
    static func single<Machine: StateMachine>(_ machines: [Machine]) throws -> Self? {
        guard let start = machines.first as? any _HeldMachine & SystemMemberMachine else {
            return nil
        }
        guard let top = try start._systemModel() as? any _LinkedComposable else { return nil }
        return try Self(checking: top, from: machines)
    }
}

extension SystemMachine where Spec.Model: _LinkedComposable, Spec.Model._Action == Spec.Action {
    static func _linkedObservation(_ initial: [Self]) throws -> LinkedGraphObservation? {
        guard let start = initial.first else { return nil }
        for machine in initial {
            guard machine.copyBounds == start.copyBounds else { throw ExplorationError.configurationMismatch }
            guard machine.snapshot.queues.allSatisfy(\.isEmpty) else {
                throw ComposedRefusal(action: "an initial state with pending messages")
            }
        }
        return try start.withIDPools {
            try LinkedGraphObservation(checking: start._systemModel(), from: initial)
        }
    }
}
