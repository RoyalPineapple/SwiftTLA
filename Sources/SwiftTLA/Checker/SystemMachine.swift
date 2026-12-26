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
    var members: [SystemMemberState]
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
    var wires: [SystemWire<Spec>] { shape.wires }
    var layout: SystemStepLayout { shape.layout }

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
        let layout = self.layout
        for number in 1..<layout.count + 1 {
            var taken = try insideStep(number, checking: &context)
            if context.linkedStepRecorder != nil {
                for index in taken.indices { taken[index].inside = number }
            }
            // A turn that is no step (`SystemScheduling.isMove`), such as one waiting with `.pending`, keeps no one busy.
            if !layout.exempt.contains(number), taken.contains(where: {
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
    func insideStep(_ number: Int, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        guard number > snapshot.queues.count else { return try delivery(on: number - 1, checking: &context) }
        var rest = number - snapshot.queues.count
        let layout = self.layout
        for (box, member) in Spec.members.enumerated() {
            guard rest > layout.memberCounts[box] else {
                return try member.inside(snapshot.members[box], rest).flatMap { inside in
                    try sending(SystemBoxStep(box: box, inside.step), onto: snapshot.queues, as: inside.action, checking: &context)
                }
            }
            rest -= layout.memberCounts[box]
        }
        return []
    }

    /// Takes the inside step `number` in place when it is a member's turn that runs in place
    /// (`SystemMemberMachine._systemTakeInPlace`): true when it ran, false when it cannot run here, nil when the step
    /// runs on a copy. Such a turn makes no request, so the system routes nothing after it and its queues stay as they
    /// are.
    mutating func takeInPlace(_ number: Int) throws -> Bool? {
        guard number > snapshot.queues.count else { return nil }
        var rest = number - snapshot.queues.count
        let counts = layout.memberCounts
        for (box, member) in Spec.members.enumerated() {
            guard rest > counts[box] else {
                guard !member.isCopies, !(snapshot.members[box].base is any ScheduledSystem) else { return nil }
                return try member.takeInPlace(&snapshot.members[box], rest)
            }
            rest -= counts[box]
        }
        return nil
    }

    /// The delivery on the wire at `index`, as the model decides it from the queue, the receiver's answer and the wire.
    func delivery(on index: Int, checking context: inout CheckingContext<CheckingRegisters>) throws -> [Step] {
        let wire = wires[index]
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
    func routing(_ settled: SystemBoxStep, onto queues: [[TransitionEffectObservation]], reserving most: [String: Int] = [:]) throws
        -> (member: Self, outputs: [TransitionEffectObservation])? {
        var members = snapshot.members
        for box in settled.members { members[box.box] = box.member }
        let wires = Self.wires(for: members)
        let before = aligned(queues, to: wires)
        // A step runs only once each link it can send on has room for the most it can send there, whatever it sends
        // this time: the linked actor waits for that room before the step (`LinkedActor.hasRoom`), and the export
        // writes the same guard.
        for (index, wire) in wires.enumerated() where !SystemRoom.ignored && wire.sender == 0 && wire.copyNumber == nil {
            guard let carried = wire.carried, let count = most[carried] else { continue }
            guard AdmissionRules.admitsBatch(before: before[index].count, after: before[index].count + count,
                                             capacity: wire.capacity) else {
                RefusalReasons.note("A wire this step can send on is full")
                return nil
            }
        }
        let routed = try Spec.route(settled.requests, onto: before, wires: wires)
        guard SystemScheduling.admits(before: before.map(\.count), after: routed.queues.map(\.count),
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

extension SystemMachine {
    /// The wires whose front message can never be delivered, whatever happens next: the built-in claim
    /// `NoStuckMailbox` fails when there is one. A front that waits for room in another wire is stuck when a wire it
    /// waits on is stuck too, since a wire drains only by delivering its front. Only waits that cannot end while the
    /// front waits count: a step's fixed reservation, and a send of a member that takes no step of its own while its
    /// inbox waits. The stuck wires are the largest set in which each waits on another, found by dropping wires until
    /// none drops.
    func stuckWires() throws -> [Int] {
        let wires = self.wires
        var waits: [Int: [Set<Int>]] = [:]
        for index in wires.indices {
            let queue = snapshot.queues[index]
            let front = SystemScheduling.frontIndex(queued: queue.count)
            guard front > 0 else { continue }
            let wire = wires[index]
            let taken = try wire.receiverSteps(snapshot.members, configuration: snapshot.configuration, front: queue[front - 1])
            // A refused message is `NoUnacceptedMessage`'s; a step that cannot start waits on something else.
            guard !taken.isEmpty else { continue }
            var rest = snapshot.queues
            rest[index].remove(at: front - 1)
            let most = Spec._mostSends(wire.delivery)
            let still = wire.carried != nil && !Spec.members[wire.linkedMember].hasProcess
            var alternatives: [Set<Int>] = []
            for step in taken {
                for settled in try Spec.settled(step, from: snapshot.members, configuration: snapshot.configuration) {
                    alternatives.append(try roomWaits(settled, onto: rest, reserving: most, countingSends: still))
                }
            }
            // A front with a way through, or one held back by anything but room, is not stuck.
            guard !alternatives.isEmpty, !alternatives.contains(where: \.isEmpty) else { continue }
            waits[index] = alternatives
        }
        var stuck = Set(waits.keys)
        func blocked(_ wire: Int) -> Bool {
            waits[wire, default: []].allSatisfy { !$0.isDisjoint(with: stuck) }
        }
        while let free = stuck.first(where: { !blocked($0) }) { stuck.remove(free) }
        return stuck.sorted()
    }

    /// The wires, by their index in this state, that `settled` waits on for room: those its reservation finds full,
    /// and, when `countingSends`, those its sends would overfill. Empty when it can run.
    func roomWaits(_ settled: SystemBoxStep, onto queues: [[TransitionEffectObservation]], reserving most: [String: Int],
                   countingSends: Bool) throws -> Set<Int> {
        var members = snapshot.members
        for box in settled.members { members[box.box] = box.member }
        let next = Self.wires(for: members)
        let before = aligned(queues, to: next)
        let current = self.wires
        func here(_ wire: SystemWire<Spec>) -> Int? { current.firstIndex { $0.delivery == wire.delivery } }
        var waits: Set<Int> = []
        for (index, wire) in next.enumerated() where wire.sender == 0 && wire.copyNumber == nil {
            guard let carried = wire.carried, let count = most[carried],
                  !AdmissionRules.admitsBatch(before: before[index].count, after: before[index].count + count,
                                              capacity: wire.capacity),
                  let wait = here(wire) else { continue }
            // An empty queue takes even more than its room (`NoQueueOverfill` then fails), so this wait ends once
            // the wire drains.
            waits.insert(wait)
        }
        guard waits.isEmpty, countingSends else { return waits }
        let routed = try Spec.route(settled.requests, onto: before, wires: next)
        for index in next.indices where !AdmissionRules.admitsBatch(before: before[index].count,
                                                                    after: routed.queues[index].count,
                                                                    capacity: next[index].capacity) {
            if let wait = here(next[index]) { waits.insert(wait) }
        }
        return waits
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
        try turnOutcomes(action, inputOnly: true)
    }

    /// Replay may select a scheduled turn by its action. Applications can only send a declared input.
    func turnOutcomes(_ action: Action, inputOnly: Bool, quiet: Bool = true) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: CheckingRegisters())
        // The app's input, as sent: its arguments need not be in any domain a check lists, such as an id the app made.
        guard let sent = try Spec.sent(action, at: snapshot.members, configuration: snapshot.configuration) else {
            guard !inputOnly else { throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }
            return try steps(checking: &context).filter { $0.action == action }.map { (machine: $0.machine, requests: $0.outputs) }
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

struct SystemStepLayout: Sendable {
    var count: Int
    var memberCounts: [Int] = []
    var runners: [(key: [Int], steps: Set<Int>)] = []
    var answers: Set<Int> = []
    var exempt: Set<Int> = []
}

protocol ScheduledSystem {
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
