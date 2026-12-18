// A system of wired models: its boxes (the members), the messages waiting on each wire, and the steps between them.
//
// Every decision is the engine model `SystemScheduling`'s (Sources/SwiftTLAEngineModels/SystemScheduling.swift),
// which our checker and TLC check alone, with boxes and wires as numbers. This file carries out what the model
// answers and nothing else: it calls a box's own generated step, pushes a request onto the end of its wire's queue,
// pops the front of a queue. A step of the model's own action is a step of the whole model: it may change the own
// part and the members it calls at once, and each request goes where the box that made it is wired. A check takes
// every step from every state; a running system takes an outside input, then the inside steps the model picks until
// it answers that the system is quiet. Both take the same steps.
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
}

/// The machine of a system: its boxes and its queues. Checked, it takes every order of the boxes' own steps and of
/// the deliveries on the wires. Run, it takes the order `SystemScheduling` picks.
public struct SystemMachine<Spec: SystemSpecification>: StateMachine {
    public typealias Snapshot = SystemSnapshot
    public typealias Action = Spec.Action
    public typealias Property = Spec.Property
    public typealias ValidationScenario = SystemValidationScenario<Spec>

    /// A system keeps no checking registers of its own. Each box's step runs with its own.
    public struct CheckingRegisters: Sendable {
        public init() {}
    }

    /// For each wire, the number of messages its queue holds: its `capacity:`, or 1.
    public static var capacities: [Int] { Spec.wires.map(\.capacity) }

    public let snapshot: SystemSnapshot

    init(members: [SystemMemberState], queues: [[TransitionEffectObservation]]) {
        snapshot = SystemSnapshot(members: members, queues: queues)
    }

    /// One step of the system: its action, the system after it, and the passed-through requests of the step.
    struct Step {
        let action: Action
        let machine: SystemMachine
        let outputs: [TransitionEffectObservation]
    }

    // MARK: The steps

    /// Every step from this state: each outside input (each passed-through action), then each inside step.
    func steps(checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        var steps: [Step] = []
        for input in try Spec.inputs(at: snapshot.members) {
            steps += sending(input.step, onto: snapshot.queues, as: input.action, checking: &context)
        }
        for number in 1..<Self._systemInsideStepCount + 1 {
            steps += try insideStep(number, checking: &context)
        }
        return steps
    }

    /// The inside steps of the system, numbered from 1: one delivery for each wire, then each member's inside steps.
    public static var _systemInsideStepCount: Int {
        Spec.members.reduce(Spec.wires.count) { $0 + $1.insideStepCount }
    }

    /// The inside step numbered `number`: the delivery on its wire, or the member's own inside step.
    func insideStep(_ number: Int, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        guard number > Spec.wires.count else { return try delivery(on: number - 1, checking: &context) }
        var rest = number - Spec.wires.count
        for (box, member) in Spec.members.enumerated() {
            guard rest > member.insideStepCount else {
                return try member.inside(snapshot.members[box], rest).flatMap { inside in
                    sending(SystemBoxStep(box: box, inside.step), onto: snapshot.queues, as: inside.action, checking: &context)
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
        let taken = try wire.receiverSteps(snapshot.members, front: queue.first)
        var rest = snapshot.queues
        rest[index] = Array(queue.dropFirst())
        switch SystemScheduling.delivery(queued: queue.count, accepted: !taken.isEmpty, discards: wire.discards) {
        case .deliver:
            return taken.flatMap { sending($0, onto: rest, as: wire.delivery, checking: &context) }
        case .discard:
            return [Step(action: wire.dropped, machine: SystemMachine(members: snapshot.members, queues: rest), outputs: [])]
        case .wait:
            return []
        }
    }

    /// The system after `step`, from `queues`: each box it changed, and each request at the end of its wire's queue,
    /// out of the system when it is passed through, or dropped when it is ignored. No step when the model does not
    /// admit the queues it would leave.
    func sending(_ step: SystemBoxStep, onto queues: [[TransitionEffectObservation]], as action: Action,
                 checking context: inout CheckingContext<CheckingRegisters>) -> [Step] {
        let routed = Spec.route(step.requests, onto: queues)
        guard SystemScheduling.admits(before: queues.map(\.count), after: routed.queues.map(\.count),
                                      capacities: Self.capacities) else {
            context._recordQueueCapacityRejection()
            return []
        }
        var members = snapshot.members
        for box in step.members { members[box.box] = box.member }
        return [Step(action: action, machine: SystemMachine(members: members, queues: routed.queues),
                     outputs: routed.outputs)]
    }

    // MARK: Running

    /// Takes the outside input `action`, then the inside steps the model picks, one at a time, until the model answers
    /// that the system is quiet. Returns the passed-through requests, in the order the steps made them.
    public mutating func run(_ action: Action) throws -> [TransitionEffectObservation] {
        var context = CheckingContext(registers: CheckingRegisters())
        var outputs = try take(steps(checking: &context).filter { $0.action == action })
        var order = SystemScheduling.firstOrder(count: Self._systemInsideStepCount)
        while try runNext(order: &order, outputs: &outputs) != 0 {}
        return outputs
    }

    /// Takes the inside step the model picks and returns its number, or zero when the model answers that the system is
    /// quiet. `order` is the scheduler's: every inside step once, the one that ran longest ago first.
    mutating func runNext(order: inout [Int], outputs: inout [TransitionEffectObservation]) throws -> Int {
        var context = CheckingContext(registers: CheckingRegisters())
        let inside = try (1..<Self._systemInsideStepCount + 1).map { try insideStep($0, checking: &context) }
        let next = SystemScheduling.nextToRun(order: order, enabled: Self.numbers(of: inside), oldestFirst: false)
        switch next {
        case 0:
            return 0
        default:
            outputs += try take(inside[next - 1])
            order = SystemScheduling.afterRunning(next, in: order)
            return next
        }
    }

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

    /// Becomes the one outcome of a step an app takes, and returns its outputs. An app's step has exactly one outcome.
    mutating func take(_ outcomes: [Step]) throws -> [TransitionEffectObservation] {
        guard let only = outcomes.first else { throw GeneratedMachineError.noMatchingSuccessor }
        guard outcomes.count == 1 else { throw GeneratedMachineError.ambiguousAction }
        self = only.machine
        return only.outputs
    }
}
