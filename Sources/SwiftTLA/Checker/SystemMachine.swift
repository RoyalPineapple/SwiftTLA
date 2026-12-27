// A system of wired models: its boxes (the members), the messages waiting on each wire, and the steps between them.
//
// Every decision is the engine model `SystemScheduling`'s (Sources/EngineModels/SystemScheduling.swift),
// which our checker and TLC check alone, with boxes and wires as numbers. This file carries out what the model
// answers and nothing else: it calls a box's own generated step, pushes a request onto the end of its wire's queue,
// pops the front of a queue. A step of the model's own action is a step of the whole model: it may change the own
// part and the members it calls at once, and each request goes where the box that made it is wired. A check takes
// every step from every state; a running system (`LiveMachine`) takes an outside input, then the inside steps the
// model picks until it answers that the system is quiet. Both take the same steps.
//
// A system is a member of other systems, to any depth. Its inside steps are numbered: first one for each wire, then
// each member's own inside steps, member by member: the turns of its process, or the deliveries inside a wired member.
// A member's inside step is a step of the system too: the requests it makes cross the member's wall in the same step,
// and are queued (as each wire's capacity admits), passed through or dropped like the requests of an outside input.
//
// SystemMembers.swift holds the plumbing that lets one machine hold boxes of different types;
// SystemMachine+Checking.swift gives the checker its view (claims, fairness, reports).

/// One state of a system: each box's state and the messages waiting on each wire, oldest first.
public struct SystemSnapshot: Hashable, Sendable {
    private enum Storage: Hashable, Sendable {
        case network([SystemMemberState])
        case owned(OwnedRoot)
    }
    private var storage: Storage

    var owned: OwnedRoot? {
        guard case .owned(let root) = storage else { return nil }
        return root
    }

    var members: [SystemMemberState] {
        get {
            switch storage {
            case .network(let members): return members
            case .owned(let root):
                do { return try root.report(root.value, configuration) } catch {
                    preconditionFailure("An owned report must project the declared member types: \(error)")
                }
            }
        }
        set {
            guard case .network = storage else { preconditionFailure("A report cannot mutate an owned value.") }
            storage = .network(newValue)
        }
    }

    init(members: [SystemMemberState], queues: [[TransitionEffectObservation]], configuration: SystemConfiguration) {
        storage = .network(members)
        self.queues = queues
        self.configuration = configuration
    }

    init(owned root: OwnedRoot, configuration: SystemConfiguration) {
        storage = .owned(root)
        queues = []
        self.configuration = configuration
    }
    let queues: [[TransitionEffectObservation]]
    /// The model's own Configuration, which its claims read. It never changes, so it is no part of the state.
    let configuration: SystemConfiguration
}

/// A system's own Configuration as its snapshot keeps it: equal to any other, because one machine never changes it.
struct SystemConfiguration: Hashable, Sendable {
    let value: any Sendable
    /// The pool of ids of each dictionary member, by its model: how many ids a check takes an id parameter over.
    /// Empty when the model runs: the app makes its own ids.
    var pools = MemberIDPools()

    static func == (_: Self, _: Self) -> Bool { true }
    func hash(into _: inout Hasher) {}
}

/// The machine of a system: its boxes and its queues. Checked, it takes every order of the boxes' own steps and of
/// the deliveries on the wires. Run, it takes the order `SystemScheduling` picks.
public struct SystemMachine<Spec: SystemSpecification>: StateMachine {
    public typealias Snapshot = SystemSnapshot
    public typealias Action = Spec.Action
    public typealias Property = Spec.Property

    /// A system keeps no checking registers of its own. Each box's step runs with its own.
    public struct CheckingRegisters: Sendable {
        public init() {}
    }

    /// For each wire, the number of messages its queue holds: its `capacity:`, or 1.
    public static var capacities: [Int] { Spec.wires.map(\.capacity) }

    public internal(set) var snapshot: SystemSnapshot
    var wires: [SystemWire<Spec>] { snapshot.owned == nil ? shape.wires : [] }
    var layout: SystemStepLayout {
        if let root = snapshot.owned { return SystemStepLayout(count: root.value._turnSites { _ in }) }
        return shape.layout
    }

    /// The system's wires and step numbering in this state. A system without copies has one shape in every state, so
    /// it is built once and kept, not rebuilt on every step.
    private var shape: (wires: [SystemWire<Spec>], layout: SystemStepLayout) {
        let key = ObjectIdentifier(Self.self)
        switch fixedSystemShapes.withLock({ $0[key] }) {
        case let kept as (wires: [SystemWire<Spec>], layout: SystemStepLayout):
            return kept
        case is Changing:
            return Self.shape(of: snapshot.members)
        default:
            let built = Self.shape(of: snapshot.members)
            let kept: any Sendable = Self.hasFixedShape ? built : Changing()
            fixedSystemShapes.withLock { $0[key] = kept }
            return built
        }
    }

    private static func shape(of members: [SystemMemberState]) -> (wires: [SystemWire<Spec>], layout: SystemStepLayout) {
        let wires = Self.wires(for: members)
        return (wires, Self.layout(members, wires))
    }

    init(members: [SystemMemberState], queues: [[TransitionEffectObservation]], configuration: SystemConfiguration) {
        snapshot = SystemSnapshot(members: members, queues: queues, configuration: configuration)
    }

    /// The model's own Configuration.
    public var configuration: Spec.Configuration {
        // `initialMachines(configuration:)` stores a `Spec.Configuration`, and every step keeps it.
        snapshot.configuration.value as! Spec.Configuration // swiftlint:disable:this force_cast
    }

    /// One step of the system: its action, the system after it, and the passed-through requests of the step.
    struct Step {
        let action: Action
        let machine: SystemMachine
        let outputs: [TransitionEffectObservation]
        var inside: Int?
    }

    // MARK: The steps

    /// Every step from this state: each outside input (each passed-through action), then each inside step. The model's
    /// actor takes an input only between two runs, so only when it is quiet: none of its own inside steps can run. Steps
    /// another actor takes do not count, and neither do the deliveries of a `@Linked` member's outputs to the model's
    /// `@Outputs` methods: a member's actor may make one at any time, also after the model's last run ended.
    func steps(checking context: inout CheckingContext<CheckingRegisters>,
               inputs: [SystemPassthrough<Spec>.Turn]? = nil, forInput: Bool = false,
               failed: (Action, NativeMachineEvaluationError) throws -> Void = { _, reason in throw reason }) throws -> [Step] {
        if let root = snapshot.owned {
            let row = try ownedRow(root.value)
            for action in row.candidates {
                if let failure = row.failures[action] { try failed(action, failure) }
            }
            return row.steps
        }
        let (inside, busy) = try insideSteps(checking: &context, forInput: forInput, failed: failed)
        guard !busy else { return inside }
        var steps: [Step] = []
        let alternatives = try withIDPools {
            try Spec.inputs(at: snapshot.members, configuration: snapshot.configuration, turns: inputs, failed: failed)
        }
        for input in alternatives {
            do {
                steps += try sending(input.step, onto: snapshot.queues, as: input.action, checking: &context)
            } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                try failed(input.action, reason)
            }
        }
        return steps + inside
    }

    /// Runs `body` with the check's id pools: a `MemberID` parameter ranges over its pool. A model held by another takes
    /// the pools of the outermost model, which the check bounded.
    func withIDPools<Result>(_ body: () throws -> Result) rethrows -> Result {
        let pools = snapshot.configuration.pools.sizes.isEmpty ? MemberIDPools.current : snapshot.configuration.pools
        return try MemberIDPools.$current.withValue(pools, operation: body)
    }

    /// Every inside step, and whether one that keeps the model from taking an input can run.
    func insideSteps(checking context: inout CheckingContext<CheckingRegisters>, forInput: Bool = false,
                     failed: (Action, NativeMachineEvaluationError) throws -> Void = { _, reason in throw reason }) throws
        -> (steps: [Step], busy: Bool) {
        var inside: [Step] = [], busy = false
        let layout = self.layout
        // The model's own process turns hold no input back (`_LinkedModel._holdsActions`): its actor takes an input
        // between two of them, as the export's busy guard and the run on the struct do. Only its members' turns and
        // the deliveries on its wires do.
        let ownTurns: Range<Int> = Spec.members.firstIndex { $0.role == "self" }.map { own in
            let start = snapshot.queues.count + layout.memberCounts[..<own].reduce(0, +) + 1
            return start..<(start + layout.memberCounts[own])
        } ?? 0..<0
        for number in 1..<layout.count + 1 {
            // An input only depends on the turns that keep the system busy.
            if forInput && (layout.exempt.contains(number) || ownTurns.contains(number)) { continue }
            var taken = try insideStep(number, checking: &context, failed: failed)
            if context.linkedStepRecorder != nil {
                for index in taken.indices { taken[index].inside = number }
            }
            // A turn that is no step (`SystemScheduling.isMove`), such as one waiting with `.pending`, keeps no one busy.
            if !layout.exempt.contains(number), !ownTurns.contains(number), taken.contains(where: {
                SystemScheduling.isMove(changed: $0.machine.snapshot != snapshot, said: !$0.outputs.isEmpty)
            }) { busy = true }
            inside += taken
        }
        return (inside, busy)
    }

    /// Static metadata describes the empty start. Each snapshot binds the same declarations to its live ids.
    static var initialLayout: SystemStepLayout {
        layout([], Spec.wires.filter { $0.bind == nil })
    }

    public static var _systemAnswerSteps: Set<Int> { initialLayout.answers }
    public static var _systemInsideStepCount: Int { initialLayout.count }
    public static var _systemLinkedRunners: [Set<Int>] { initialLayout.runners.map(\.steps) }

    static func layout(_ states: [SystemMemberState], _ wires: [SystemWire<Spec>]) -> SystemStepLayout {
        var result = SystemStepLayout(count: wires.count)
        for (index, wire) in wires.enumerated() {
            if wire.carried == nil { result.answers.insert(index + 1) }
        }
        for (box, member) in Spec.members.enumerated() {
            let state = states.isEmpty ? nil : states[box]
            let start = result.count
            let numbers: [Int?] = member.isCopies ? state?.copies.map(\.number) ?? [] : [nil]
            for number in numbers {
                let key = [box] + (number.map { [$0] } ?? [])
                let nested = (state?.base as? any ScheduledSystem)?.layout
                let count = nested?.count ?? member.insideStepCount
                let offset = result.count
                let runners = nested?.runners ?? member.linkedRunners.enumerated().map { ([$0.offset], $0.element) }
                let children = runners.map { (key + $0.key, Set($0.steps.map { offset + $0 })) }
                if member.isLinked {
                    var own = Set((offset + 1)..<(offset + count + 1)).subtracting(children.flatMap { $0.1 })
                    for (index, wire) in wires.enumerated()
                        where wire.linkedMember == box && wire.carried != nil && wire.copyNumber == number {
                        own.insert(index + 1)
                    }
                    result.runners.append((key, own))
                }
                result.runners += children
                result.answers.formUnion((nested?.answers ?? member.answerSteps).map { offset + $0 })
                result.count += count
            }
            result.memberCounts.append(result.count - start)
        }
        result.exempt = result.answers.union(result.runners.flatMap(\.steps))
        return result
    }

    static func wires(for members: [SystemMemberState]) -> [SystemWire<Spec>] {
        Spec.wires.enumerated().flatMap { index, template -> [SystemWire<Spec>] in
            var bound = template.bind.map { bind in members[template.linkedMember].copies.map { bind($0.number) } } ?? [template]
            for slot in bound.indices { bound[slot].declaration = index }
            return bound
        }
    }

    /// Keep a FIFO by its typed delivery action, even when inserting an id changes every later index.
    func aligned(_ queues: [[TransitionEffectObservation]], to next: [SystemWire<Spec>]) -> [[TransitionEffectObservation]] {
        let wires = self.wires
        if wires.elementsEqual(next, by: { $0.delivery == $1.delivery }) { return queues }
        let previous = Dictionary(uniqueKeysWithValues: zip(wires.map(\.delivery), queues))
        return next.map { previous[$0.delivery] ?? [] }
    }

    /// The inside step numbered `number`: the delivery on its wire, or the member's own inside step.
    func insideStep(_ number: Int, checking context: inout CheckingContext<CheckingRegisters>,
                    includeStutters: Bool = true,
                    failed: (Action, NativeMachineEvaluationError) throws -> Void = { _, reason in throw reason }) throws -> [Step] {
        if let root = snapshot.owned {
            let row = try ownedRow(root.value, inside: number, inputs: false, includeStutters: includeStutters)
            for action in row.candidates {
                if let failure = row.failures[action] { try failed(action, failure) }
            }
            return row.steps
        }
        func evaluate(_ action: Action, _ body: () throws -> [Step]) throws -> [Step] {
            do { return try body() } catch let reason as NativeMachineEvaluationError where reason.isModelEvaluationFailure {
                try failed(action, reason)
                return []
            }
        }
        guard number > snapshot.queues.count else {
            let wire = wires[number - 1]
            return try evaluate(wire.delivery) { try delivery(on: number - 1, wire: wire, checking: &context) }
        }
        var rest = number - snapshot.queues.count
        let layout = self.layout
        for (box, member) in Spec.members.enumerated() {
            guard rest > layout.memberCounts[box] else {
                // A step that touches an owned member has to see the entire holder. Its own box
                // carries the process position but cannot execute the step on its own.
                if box == 0, let turns = Spec._wholeTurns {
                    let bindings = turns(try _systemModelForStep())
                    return try bindings.filter { $0.binding.site == rest }.flatMap { turn in
                        let action = turn.binding.action
                        return try evaluate(action) {
                            let outcomes = try Spec.ownSteps(snapshot.members, snapshot.configuration) {
                                try Spec.takeWholeTurn(turn, on: &$0)
                            }
                            return try outcomes.flatMap { try sending($0, onto: snapshot.queues, as: action, checking: &context) }
                        }
                    }
                }
                return try member.inside(snapshot.members[box], rest, failed: failed).flatMap { inside in
                    try evaluate(inside.action) {
                        try sending(SystemBoxStep(box: box, inside.step), onto: snapshot.queues, as: inside.action, checking: &context)
                    }
                }
            }
            rest -= layout.memberCounts[box]
        }
        return []
    }

    /// Takes the inside step `number` in place when it is a member's turn that runs in place
    /// (`SystemMemberMachine._systemTakeInPlace`): true when it moved, false when it cannot run here or it stuttered
    /// (changed nothing and said nothing: no step), nil when the step
    /// runs on a copy. Such a turn makes no request, so the system routes nothing after it and its queues stay as they
    /// are.
    mutating func takeInPlace(_ number: Int) throws -> Bool? {
        guard snapshot.owned == nil else { return nil }
        guard number > snapshot.queues.count else { return nil }
        var rest = number - snapshot.queues.count
        let counts = layout.memberCounts
        for (box, member) in Spec.members.enumerated() {
            guard rest > counts[box] else {
                if box == 0, Spec._wholeTurns != nil { return nil }
                guard !member.isCopies, !(snapshot.members[box].base is any ScheduledSystem) else { return nil }
                return try member.takeInPlace(&snapshot.members[box], rest)
            }
            rest -= counts[box]
        }
        return nil
    }

    /// The delivery on the wire at `index`, as the model decides it from the queue, the receiver's answer and the wire.
    private func delivery(on index: Int, wire: SystemWire<Spec>, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        let queue = snapshot.queues[index]
        let front = SystemScheduling.frontIndex(queued: queue.count)
        let message = front == 0 ? nil : queue[front - 1]
        let taken = try wire.receiverSteps(snapshot.members, configuration: snapshot.configuration, front: message)
        // A refused message waits, and `NoUnacceptedMessage` fails in this state. A receiver that only waits for room
        // to send in takes the message: it waits too, but refuses nothing.
        switch SystemScheduling.delivery(queued: queue.count, accepted: try accepts(wire, front: message, taking: taken)) {
        case .deliver:
            var rest = snapshot.queues
            rest[index].remove(at: front - 1)
            return try taken.flatMap { try sending($0, onto: rest, as: wire.delivery, checking: &context) }
        case .wait:
            return []
        }
    }

    /// The system after `step`, from `queues`: each box it changed, and each request at the end of its wire's queue,
    /// out of the system when it is passed through, or dropped when it is ignored. No step when the model does not
    /// admit the queues it would leave.
    func sending(_ step: SystemBoxStep, onto queues: [[TransitionEffectObservation]], as action: Action,
                 checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        var steps: [Step] = []
        // An `@Owned` member's outputs are taken inside the step, by the model's `@Outputs` methods, before the rest is
        // routed.
        let most = Spec._mostSends(action)
        for settled in try Spec.settled(step, from: snapshot.members, configuration: snapshot.configuration) {
            guard let routed = try routing(settled, onto: queues, reserving: most) else {
                context._recordQueueCapacityRejection()
                continue
            }
            steps.append(Step(action: action, machine: routed.member, outputs: routed.outputs))
        }
        return steps
    }

    /// Nested and top-level turns commit the same complete batch or roll it back.
    func routing(_ settled: SystemBoxStep, onto queues: [[TransitionEffectObservation]], reserving most: [String: Int]? = nil) throws
        -> (member: Self, outputs: [TransitionEffectObservation])? {
        var members = snapshot.members
        for box in settled.members { members[box.box] = box.member }
        let wires = Self.wires(for: members)
        let before = aligned(queues, to: wires)
        // A step runs only once each link it can send on has room for the most it can send there, whatever it sends
        // this time: the linked actor waits for that room before the step (`LinkedActor.hasRoom`), and the export
        // writes the same guard.
        for (index, wire) in wires.enumerated() where !SystemRoom.ignored && wire.sender == 0 && wire.copyNumber == nil {
            guard let most, let carried = wire.carried, carried.hasPrefix(LinkedDoorSend.effectName("")) else { continue }
            let link = String(carried.dropFirst(LinkedDoorSend.effectName("").count))
            // Every link of a step the gate counted has a count, zero included: a missing one would reserve no room.
            guard let count = most[link] else { preconditionFailure("No count of what this step sends on `\(link)`.") }
            guard AdmissionRules.admitsBatch(before: before[index].count, after: before[index].count + count,
                                             capacity: wire.capacity) else {
                RefusalReasons.note("A wire this step can send on is full")
                return nil
            }
        }
        let routed = try Spec.route(settled.requests, onto: before, wires: wires)
        // While room is `ignored` the question is only whether the receiver takes the message: the gate refuses a step
        // that needs more than a link holds, so what it would send there is no refusal.
        guard SystemRoom.ignored || SystemScheduling.admits(before: before.map(\.count), after: routed.queues.map(\.count),
                                                            capacities: wires.map(\.capacity)) else {
            RefusalReasons.note("A wire this step sends on is full")
            return nil
        }
        return (Self(members: members, queues: routed.queues, configuration: snapshot.configuration), routed.outputs)
    }

    // MARK: Running

    // A running system is a `LiveMachine` (Runtime/LiveMachine.swift): `send` takes an outside input, then the inside
    // steps `SystemScheduling` picks until none can run, through `_liveInputOutcomes` and `_liveInsideOutcomes` below.

    /// The numbers of the inside steps that the model enables: those with a step.
    static func numbers(of inside: [[Step]]) -> [Int] {
        inside.indices.filter { !inside[$0].isEmpty }.map { $0 + 1 }
    }

    /// Whether the system is idle, as the model decides it: no message waits on any of its wires, no inside step is
    /// enabled, and every member is idle, so no message waits at any depth inside it.
    public var isIdle: Bool {
        get throws {
            var context = CheckingContext(registers: CheckingRegisters())
            if let root = snapshot.owned {
                return try Self.ownedReadiness(root.value, exhaustive: true).isIdle
            }
            let inside = try (1..<layout.count + 1).map { try insideStep($0, checking: &context) }
            let members = Spec.members
            let membersIdle = try members.indices.allSatisfy { try members[$0].idle(snapshot.members[$0]) }
            return SystemScheduling.isIdle(length: snapshot.queues.map(\.count), enabled: Self.numbers(of: inside),
                                           membersIdle: membersIdle)
        }
    }

    /// Whether the receiver of some wire refuses the message at the front of its queue, as the model decides it: the
    /// built-in claim `NoUnacceptedMessage` fails. A delivery held back by the capacity rule is not a refusal.
    func refusesAFront() throws -> Bool {
        let wires = self.wires
        return try wires.indices.contains { index in
            let queue = snapshot.queues[index]
            let front = SystemScheduling.frontIndex(queued: queue.count)
            let message = front == 0 ? nil : queue[front - 1]
            let taken = try wires[index].receiverSteps(snapshot.members, configuration: snapshot.configuration, front: message)
            return SystemScheduling.isUnaccepted(queued: queue.count, accepted: try accepts(wires[index], front: message, taking: taken))
        }
    }

    /// Whether the receiver on `wire` takes `front`: it has a step for it, or it would have one once the links it
    /// sends on have room (`SystemRoom`).
    func accepts(_ wire: SystemWire<Spec>, front: TransitionEffectObservation?, taking taken: [SystemBoxStep]) throws -> Bool {
        guard taken.isEmpty, front != nil, !SystemRoom.ignored else { return !taken.isEmpty }
        return try !SystemRoom.$ignored.withValue(true) {
            try wire.receiverSteps(snapshot.members, configuration: snapshot.configuration, front: front)
        }.isEmpty
    }
}

/// A system as an application runs it. Its outputs are the requests that leave it: its own effects that no wire carries
/// and its members' passed-through effects, as the generated `Output` enum. A handler gets the author's struct.
extension SystemMachine: LiveMachine {
    public typealias Output = Spec.Output

    public static var _liveInsideStepCount: Int { _systemInsideStepCount }

    public static var _liveLinkedRunners: [Set<Int>] { _systemLinkedRunners }

    /// Only an action a passed-through input names is sent from outside; a member's turn is a step inside.
    public static func _isInput(_ action: Action) -> Bool { (try? _systemFormalCall(for: action)) != nil }

    public static func _notAnInput(_: Action) -> any Error { LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }

    public func _liveInputOutcomes(_ action: Action) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        try turnOutcomes(action, inputOnly: true)
    }

    /// Replay may select a scheduled turn by its action. Applications can only send a declared input.
    ///
    /// Every outcome is worked out, in the check's order, even in an application's run: a wire refuses a run only after
    /// the author's step, so a pick made inside the step could land on a run the wire then refuses. The caller picks
    /// among the outcomes.
    func turnOutcomes(_ action: Action, inputOnly: Bool, quiet: Bool = true) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        try withoutPicking { try allTurnOutcomes(action, inputOnly: inputOnly, quiet: quiet) }
    }

    private func allTurnOutcomes(_ action: Action, inputOnly: Bool, quiet: Bool) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: CheckingRegisters())
        if let root = snapshot.owned {
            if inputOnly && !Self._isInput(action) { throw Self._notAnInput(action) }
            let row = try ownedRow(root.value, selected: action, quiet: quiet, supplied: true)
            if let error = row.failures[action] { throw error }
            return row.steps.map { ($0.machine, $0.outputs) }
        }
        // The app's input, as sent: its arguments need not be in any domain a check lists, such as an id the app made.
        guard let sent = try Spec.sent(action, at: snapshot.members, configuration: snapshot.configuration) else {
            guard !inputOnly else { throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }
            return try selectedSteps(for: action, checking: &context).map { (machine: $0.machine, requests: $0.outputs) }
        }
        // Busy is decided over every outcome of the inside steps, with no random pick: one pick that is no step would
        // let the input in while another pick keeps the model running.
        if quiet, try ChoicePicker.$current.withValue(nil, operation: { try insideSteps(checking: &context).busy }) {
            return []
        }
        return try sent.flatMap { try sending($0, onto: snapshot.queues, as: action, checking: &context) }
            .map { (machine: $0.machine, requests: $0.outputs) }
    }

    /// Whether the input `action` would have an outcome from this state if the model were quiet, while it is busy.
    public func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool {
        try !turnOutcomes(action, inputOnly: true, quiet: false).isEmpty
    }

    public mutating func _liveTakeInPlace(_ number: Int) throws -> Bool? {
        try takeInPlace(number)
    }

    /// Every outcome, as `turnOutcomes` works them out; the run picks among them.
    public func _liveInsideOutcomes(_ number: Int) throws -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: CheckingRegisters())
        return try withoutPicking {
            try insideStep(number, checking: &context, includeStutters: false)
        }.map { (machine: $0.machine, requests: $0.outputs) }
    }

    public static func _liveOutput(_ request: TransitionEffectObservation) throws -> Spec.Output {
        try Spec.output(request)
    }

    public var _liveState: Spec.Model {
        get throws { try Self.model(at: snapshot, exhaustive: false) }
    }
}

struct SystemStepLayout: Sendable {
    var count: Int
    var memberCounts: [Int] = []
    var runners: [(key: [Int], steps: Set<Int>)] = []
    var answers: Set<Int> = []
    var exempt: Set<Int> = []
}

protocol ScheduledSystem {
    func projection(of snapshot: SystemSnapshot, layout: SystemProjection) throws -> TLAStateProjection
    var layout: SystemStepLayout { get }
    /// Whether the system's wires and step numbering are the same in every state.
    static var hasFixedShape: Bool { get }
    /// Whether the system has an input: an action of its own or of a member that it passes through.
    static var declaresInput: Bool { get }
}

extension SystemMachine {
    static var hasFixedShape: Bool { Spec.members.allSatisfy(\.hasFixedShape) }
}

/// By system type: the shape of a system whose shape never changes, or `Changing` for a system with copies.
private let fixedSystemShapes = Locked<[ObjectIdentifier: any Sendable]>([:])

/// Marks a system type whose shape changes with its copies, so it is built in each state.
private struct Changing: Sendable {}

extension SystemMachine: ScheduledSystem {
    static var declaresInput: Bool { Spec.passthroughs.contains { $0.input != nil } }
}

/// Whether a step that waits for room on its links counts as taking a message: while `ignored`, the system machine
/// does not wait for that room, so a receiver that only waits is told apart from one that refuses (`NoUnacceptedMessage`).
enum SystemRoom {
    @TaskLocal static var ignored = false
}
