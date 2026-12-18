// A system of wired models: its boxes (the members), the messages waiting on each wire, and the steps between them.
//
// Every decision is the engine model `SystemScheduling`'s (Sources/SwiftTLAEngineModels/SystemScheduling.swift),
// which our checker and TLC check alone, with boxes and wires as numbers. This file carries out what the model
// answers and nothing else: it calls a box's own generated step, pushes a request onto the end of its wire's queue,
// pops the front of a queue. A check takes every step from every state; a running system takes an outside input, then
// the inside steps the model picks until it answers that the system is quiet. Both take the same steps.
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

    /// The number of messages one queue holds.
    public static var capacity: Int { PairedMachines.defaultCapacity }

    public let snapshot: SystemSnapshot

    init(members: [SystemMemberState], queues: [[TransitionEffectObservation]]) {
        snapshot = SystemSnapshot(members: members, queues: queues)
    }

    /// One step of the system: its action, the system after it, and the requests of the step that no wire carries.
    struct Step {
        let action: Action
        let machine: SystemMachine
        let outputs: [TransitionEffectObservation]
    }

    // MARK: The steps

    /// Every step from this state: each outside input of each box, then each delivery the model enables.
    func steps(checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        var steps: [Step] = []
        for box in Spec.members.indices {
            for input in try Spec.inputs(of: box, at: snapshot.members[box]) {
                steps += sending(input.step, of: box, onto: snapshot.queues, as: input.action, checking: &context)
            }
        }
        for wire in Spec.wires.indices {
            steps += try delivery(on: wire, checking: &context)
        }
        return steps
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
            return taken.flatMap { sending($0, of: wire.receiver, onto: rest, as: wire.delivery, checking: &context) }
        case .discard:
            return [Step(action: wire.dropped, machine: SystemMachine(members: snapshot.members, queues: rest), outputs: [])]
        case .wait:
            return []
        }
    }

    /// The system after `step` of the box at `box`, from `queues`: each request at the end of its wire's queue, or out
    /// of the system. No step when the model does not admit the queues it would leave.
    func sending(_ step: SystemMemberStep, of box: Int, onto queues: [[TransitionEffectObservation]], as action: Action,
                 checking context: inout CheckingContext<CheckingRegisters>) -> [Step] {
        let routed = Spec.route(step.requests, from: box, onto: queues)
        guard SystemScheduling.admits(before: queues.map(\.count), after: routed.queues.map(\.count),
                                      capacity: Self.capacity) else {
            context._recordQueueCapacityRejection()
            return []
        }
        var members = snapshot.members
        members[box] = step.member
        return [Step(action: action, machine: SystemMachine(members: members, queues: routed.queues),
                     outputs: routed.outputs)]
    }

    // MARK: Running

    /// Takes the outside input `action`, then the inside steps the model picks, one at a time, until the model answers
    /// that the system is quiet. Returns the requests no wire carries, in the order the steps made them.
    public mutating func run(_ action: Action) throws -> [TransitionEffectObservation] {
        var context = CheckingContext(registers: CheckingRegisters())
        var outputs = try take(steps(checking: &context).filter { $0.action == action })
        var order = SystemScheduling.firstOrder(count: Spec.wires.count)
        while try runNext(order: &order, outputs: &outputs) != 0 {}
        return outputs
    }

    /// Takes the inside step the model picks and returns its number, or zero when the model answers that the system is
    /// quiet. `order` is the scheduler's: every inside step once, the one that ran longest ago first.
    mutating func runNext(order: inout [Int], outputs: inout [TransitionEffectObservation]) throws -> Int {
        var context = CheckingContext(registers: CheckingRegisters())
        let inside = try Spec.wires.indices.map { try delivery(on: $0, checking: &context) }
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

    /// Becomes the one outcome of a step an app takes, and returns its outputs. An app's step has exactly one outcome.
    mutating func take(_ outcomes: [Step]) throws -> [TransitionEffectObservation] {
        guard let only = outcomes.first else { throw GeneratedMachineError.noMatchingSuccessor }
        guard outcomes.count == 1 else { throw GeneratedMachineError.ambiguousAction }
        self = only.machine
        return only.outputs
    }
}
