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
    let members: [SystemMemberState]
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

    public let snapshot: SystemSnapshot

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
    }

    // MARK: The steps

    /// Every step from this state: each outside input (each passed-through action), then each inside step. The model's
    /// actor takes an input only between two runs, so only when it is quiet: none of its own inside steps can run. Steps
    /// another actor takes do not count, and neither do the deliveries of a `@Linked` member's outputs to the model's
    /// `@Outputs` methods: a member's actor may make one at any time, also after the model's last run ended.
    func steps(checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        let (inside, busy) = try insideSteps(checking: &context)
        guard !busy else { return inside }
        var steps: [Step] = []
        let inputs = try withIDPools { try Spec.inputs(at: snapshot.members, configuration: snapshot.configuration) }
        for input in inputs {
            steps += try sending(input.step, onto: snapshot.queues, as: input.action, checking: &context)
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
    private func insideSteps(checking context: inout CheckingContext<CheckingRegisters>) throws -> (steps: [Step], busy: Bool) {
        var inside: [Step] = [], busy = false
        for number in 1..<Self._systemInsideStepCount + 1 {
            let taken = try insideStep(number, checking: &context)
            if !taken.isEmpty && !Self.quietExempt.contains(number) { busy = true }
            inside += taken
        }
        return (inside, busy)
    }

    /// The inside steps that may be enabled when the model's actor takes an input: those the actors of its `@Linked`
    /// members take, and the deliveries of their outputs to the model's `@Outputs` methods.
    static var quietExempt: Set<Int> { Set(_systemLinkedRunners.joined()).union(_systemAnswerSteps) }

    /// The deliveries of a `@Linked` member's outputs to the `@Outputs` method of the model holding it, at any depth:
    /// the model's own actor takes them, but a member's actor may enable one at any time.
    public static var _systemAnswerSteps: Set<Int> {
        var answers = Set(Spec.wires.indices.filter { Spec.wires[$0].carried == nil }.map { $0 + 1 })
        var offset = Spec.wires.count
        for member in Spec.members {
            answers.formUnion(member.answerSteps.map { offset + $0 })
            offset += member.insideStepCount
        }
        return answers
    }

    /// The inside steps of the system, numbered from 1: one delivery for each wire, then each member's inside steps.
    public static var _systemInsideStepCount: Int {
        Spec.members.reduce(Spec.wires.count) { $0 + $1.insideStepCount }
    }

    /// The inside steps that each `@Linked` member's actor takes, one set for each linked member at any depth: the
    /// delivery on each wire into the member (the messages sent through its door) and the member's own inside steps,
    /// but those its own linked members' actors take. Every other inside step is the model's own actor's, also the
    /// delivery of a linked member's outputs to the model's `@Outputs` method: it comes back as a later step of the model.
    public static var _systemLinkedRunners: [Set<Int>] {
        let members = Spec.members
        var into: [Int: Set<Int>] = [:]
        // A wire that carries a named message is a door: it delivers into its linked member.
        for (index, wire) in Spec.wires.enumerated() where wire.carried != nil && members[wire.linkedMember].isLinked {
            into[wire.linkedMember, default: []].insert(index + 1)
        }
        var runners: [Set<Int>] = []
        var offset = Spec.wires.count
        for (box, member) in members.enumerated() {
            let nested = member.linkedRunners.map { Set($0.map { offset + $0 }) }
            if member.isLinked {
                let own = Set((offset + 1)..<(offset + member.insideStepCount + 1)).subtracting(nested.joined())
                runners.append(own.union(into[box] ?? []))
            }
            runners += nested
            offset += member.insideStepCount
        }
        return runners
    }

    /// The inside step numbered `number`: the delivery on its wire, or the member's own inside step.
    func insideStep(_ number: Int, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        guard number > Spec.wires.count else { return try delivery(on: number - 1, checking: &context) }
        var rest = number - Spec.wires.count
        for (box, member) in Spec.members.enumerated() {
            guard rest > member.insideStepCount else {
                return try member.inside(snapshot.members[box], rest).flatMap { inside in
                    try sending(SystemBoxStep(box: box, inside.step), onto: snapshot.queues, as: inside.action, checking: &context)
                }
            }
            rest -= member.insideStepCount
        }
        return []
    }

    /// The delivery on the wire at `index`, as the model decides it from the queue, the receiver's answer and the wire.
    func delivery(on index: Int, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        let wire = Spec.wires[index]
        let queue = snapshot.queues[index]
        let front = SystemScheduling.frontIndex(queued: queue.count)
        let message = front == 0 ? nil : queue[front - 1]
        let taken = try wire.receiverSteps(snapshot.members, configuration: snapshot.configuration, front: message)
        // A refused message waits, and `NoUnacceptedMessage` fails in this state.
        switch SystemScheduling.delivery(queued: queue.count, accepted: !taken.isEmpty) {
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
        for settled in try Spec.settled(step, from: snapshot.members, configuration: snapshot.configuration) {
            let routed = Spec.route(settled.requests, onto: queues)
            guard SystemScheduling.admits(before: queues.map(\.count), after: routed.queues.map(\.count),
                                          capacities: Self.capacities) else {
                context._recordQueueCapacityRejection()
                continue
            }
            var members = snapshot.members
            for box in settled.members { members[box.box] = box.member }
            steps.append(Step(action: action, machine: SystemMachine(members: members, queues: routed.queues,
                configuration: snapshot.configuration), outputs: routed.outputs))
        }
        return steps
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
            let inside = try (1..<Self._systemInsideStepCount + 1).map { try insideStep($0, checking: &context) }
            let members = Spec.members
            let membersIdle = try members.indices.allSatisfy { try members[$0].idle(snapshot.members[$0]) }
            return SystemScheduling.isIdle(length: snapshot.queues.map(\.count), enabled: Self.numbers(of: inside),
                                           membersIdle: membersIdle)
        }
    }

    /// Whether the receiver of some wire refuses the message at the front of its queue, as the model decides it: the
    /// built-in claim `NoUnacceptedMessage` fails. A delivery held back by the capacity rule is not a refusal.
    func refusesAFront() throws -> Bool {
        try Spec.wires.indices.contains { index in
            let queue = snapshot.queues[index]
            let front = SystemScheduling.frontIndex(queued: queue.count)
            let taken = try Spec.wires[index].receiverSteps(snapshot.members, configuration: snapshot.configuration,
                                                            front: front == 0 ? nil : queue[front - 1])
            return SystemScheduling.isUnaccepted(queued: queue.count, accepted: !taken.isEmpty)
        }
    }
}

/// A system as an application runs it. Its outputs are the requests that leave it: its own effects that no wire carries
/// and its members' passed-through effects, as the generated `Output` enum. A handler gets the author's struct.
extension SystemMachine: LiveMachine {
    public typealias Output = Spec.Output

    public static var _liveInsideStepCount: Int { _systemInsideStepCount }

    public static var _liveLinkedRunners: [Set<Int>] { _systemLinkedRunners }

    public func _liveInputOutcomes(_ action: Action) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: CheckingRegisters())
        // The app's input, as sent: its arguments need not be in any domain a check lists, such as an id the app made.
        guard let sent = try Spec.sent(action, at: snapshot.members, configuration: snapshot.configuration) else {
            return try steps(checking: &context).filter { $0.action == action }.map { (machine: $0.machine, requests: $0.outputs) }
        }
        guard try !insideSteps(checking: &context).busy else { return [] }
        return try sent.flatMap { try sending($0, onto: snapshot.queues, as: action, checking: &context) }
            .map { (machine: $0.machine, requests: $0.outputs) }
    }

    public func _liveInsideOutcomes(_ number: Int) throws -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: CheckingRegisters())
        return try insideStep(number, checking: &context).map { (machine: $0.machine, requests: $0.outputs) }
    }

    public static func _liveOutput(_ request: TransitionEffectObservation) throws -> Spec.Output {
        try Spec.output(request)
    }

    public var _liveState: Spec.Model {
        get throws { try _systemModel() }
    }
}
