import Observation

// The one way an application runs a model, with members or without: the system machine's run. A model is a box with
// inputs (its actions), inside steps (the turns of its process; for a model with members, the deliveries on its wires
// and its members' inside steps) and outputs (what leaves the top: its own effects and its members' passed-through
// effects). A single model is a system of one box.
//
//     var machine = try Home.Interleaving.makeMachine()
//     let outputs = try machine.send(.press)
//
//     let session = machine.connect { output, state in
//         switch output { case .ring: bell.ring() ; case .show(let level): display.show(level) }
//     }
//     try session.send(.press)
//
// A send commits one input and its internal turns. LiveExecution decides when to wait,
// retry or settle. SystemScheduling orders the concrete sites in each turn.
//
// A step whose `try #oneOf(values)` has several values takes one at random, as `values.randomElement()` would, and
// skips a value that a later `#when` refuses. The check tried every value, so the pick is always a step the check
// took. `send(_:using:)` takes the generator, as Swift's `randomElement(using:)` does, so a test can repeat a run.

/// Strength comes from the same bound fairness conditions used in the check.
@_documentation(visibility: internal)
public protocol _TurnScheduling {
    static var _requiresOldestFirst: Bool { get }
}

extension _TurnScheduling {
    public static var _requiresOldestFirst: Bool { false }
}

/// The single writer's order. It lives with the actor or session, outside the
/// author's value and outside every snapshot. Fixed sites need no address map.
@_documentation(visibility: internal)
public struct _TurnOrder: Sendable {
    var positions: [Int] = []
    private var previous: [_OwnedTurn?] = []

    mutating func reconcile(_ sites: [_OwnedTurn?]) {
        guard previous != sites else { return }
        // Translate old positions to current names. Zero denotes a departed
        // site and never appears in the one-based list of present positions.
        var current: [_OwnedTurn: Int] = [:]
        for (index, site) in sites.enumerated() {
            if let site { current[site] = index + 1 }
        }
        let translated = positions.map { position in
            previous[position - 1].flatMap { current[$0] } ?? 0
        }
        positions = Scheduler.reconcile(SystemScheduling.firstOrder(count: sites.count), in: translated)
        previous = sites
    }
}

/// A machine an application runs: the generated machine of a model, or the `SystemMachine` of a model with members.
/// `@TLAModel` gives the conformance; the library gives `send(_:)` and `connect(_:isolation:)`.
public protocol LiveMachine: StateMachine, _TurnScheduling {
    /// What leaves the model: its `@Outputs` enum, or, for a model with members, the generated `Output` enum.
    associatedtype Output
    /// The state a handler gets with an output: the model's state right after the step that made it.
    associatedtype LiveState
    /// The number of the model's inside steps, numbered from 1.
    @_documentation(visibility: internal)
    static var _liveInsideStepCount: Int { get }
    /// The error a send of `action`, which is not an input, throws.
    @_documentation(visibility: internal)
    static func _notAnInput(_ action: Action) -> any Error
    /// The deferred sites of each linked member. A value send includes these in its run. An actor
    /// queues one later run for the whole composition after accepting an input.
    @_documentation(visibility: internal)
    static var _liveLinkedRunners: [Set<Int>] { get }
    /// Whether `action` takes a value only the model's holder sends. Such an action runs only inside its holder, which
    /// calls the author's method itself; sent from outside, it is refused, since no check covered it there.
    @_documentation(visibility: internal)
    static func _sentByHolder(_ action: Action) -> Bool
    /// The outcomes of the input `action` as one step: the machine after it, and the requests that left the model.
    @_documentation(visibility: internal)
    func _liveInputOutcomes(_ action: Action, services: ServiceCalls?) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    /// Whether the input `action` has an outcome from this state and only waits because the model is busy: one of its
    /// inside steps can still run (`SystemMachine`'s busy rule), such as a member's startup steps before any run.
    @_documentation(visibility: internal)
    func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool
    /// The outcomes of the inside step `number`: none when it cannot run.
    @_documentation(visibility: internal)
    func _liveInsideOutcomes(_ number: Int, services: ServiceCalls?) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    /// A process population has a scheduled position for each binding, even
    /// when that member is disabled. Listing positions never runs a step.
    @_documentation(visibility: internal)
    func _liveSites() throws -> [(number: Int, binding: Action?)]
    /// Execute on this value. A refusal throws before the next operation is requested.
    @_documentation(visibility: internal)
    mutating func _liveRunOnModel(_ action: Action?, services: ServiceCalls?, admitted: Bool, everyStep: Bool, guarded: Bool,
                                  committed: inout Int, schedule: inout _TurnOrder,
                                  deliver: ([Output], Self) throws -> Void) throws
    /// One request that left the model, as the application receives it.
    @_documentation(visibility: internal)
    static func _liveOutput(_ request: TransitionEffectObservation) throws -> Output
    @_documentation(visibility: internal)
    var _liveState: LiveState { get throws }
}

/// Why a run stopped before it ended. The machine holds the state after its last step; no step is half applied.
public enum MachineRunError: Error, Equatable, Sendable {
    /// A handler sent an input while the session was still running the one before it. Send it after `send` returns.
    case sendInsideHandler
    /// The model took `steps` inside steps after its input and could still take another. A model whose inside steps
    /// never stop is a modelling error.
    case stillRunning(steps: Int)
    /// The input takes a value only the model's holder sends (an action parameter without `@In`). It runs only inside
    /// the model that holds this one, where the holder's check covers it.
    case sentByHolder
}

private extension ActorMachine {
    // Includes requests reached through mounted members.
    static var needsGateway: Bool { Gateway.self != NoServices.self }
}

/// One run of a machine: its input, then the inside steps `SystemScheduling` picks until none can run.
struct MachineRun<Machine: LiveMachine> {
    typealias Outcome = (machine: Machine, requests: [TransitionEffectObservation])

    /// The scheduler's order: every inside step once, the one that ran longest ago first. A process population has
    /// one inside step for each turn of each member, in binding order.
    private var schedule = _TurnOrder()
    var order: [Int] { schedule.positions }
    /// The inside steps the run has taken.
    var taken: Int { execution.committed }
    /// The inside steps this run leaves alone: for an inbox run, the deferred deliveries.
    let held: Set<Int>
    /// Where the run's random picks come from. Nil: a step with several outcomes throws
    /// `GeneratedMachineError.ambiguousAction`, as the checker runs its own engine models, so a check gives the same
    /// report every time.
    let picker: ChoicePicker?
    /// The requests the model's processes send to services, and the replies. A service call's step waits until its
    /// reply is here; a machine with no gateway never gets one.
    let services: ServiceCalls?
    /// Whether the run stops at the step guard (`LiveExecution.stepAdmission`): every run of an application's model
    /// does. The library's own runs of its engine models do not.
    private var execution: LiveExecution

    init(holding held: Set<Int> = [], picking picker: ChoicePicker? = nil, services: ServiceCalls? = nil,
         guarded: Bool = true) {
        // The first take already builds the order from the actual populations.
        // Asking the type here would also build a layout for the empty system.
        self.held = held
        self.picker = picker
        self.services = services
        execution = LiveExecution(stepLimit: guarded ? SystemScheduling.maximumInsideSteps() : Int.max)
    }

    /// How many inside steps `machine` has now: a system with copies numbers its steps in each state.
    static func insideStepCount(of machine: Machine) -> Int {
        (machine as? any ScheduledSystem)?.layout.count ?? Machine._liveInsideStepCount
    }

    /// Runs `body` as the app takes a step: choices from the run's picker, and a false `assert` stops the program.
    private func live<Value>(_ body: () throws -> Value) rethrows -> Value {
        try Self.live(picking: picker, body)
    }

    /// `live`, with the choices from `picker`, or every choice when it is nil.
    private static func live<Value>(picking picker: ChoicePicker?, _ body: () throws -> Value) rethrows -> Value {
        try _AuthoredAssertions.$live.withValue(true) {
            // Without a picker the run takes every choice: a step that picks in place may not pick on its own.
            try ChoicePicker.$current.withValue(picker ?? ChoicePicker.never) { try body() }
        }
    }

    /// The input `action` as one step from `machine`. When it has no outcome, the error says why.
    func input(_ action: Machine.Action, to machine: Machine) throws -> Outcome {
        let (outcomes, reason) = try RefusalReasons.collecting {
            try live { try machine._liveInputOutcomes(action, services: services) }
        }
        return try Self.pick(outcomes, using: picker, missing: .noMatchingSuccessor(reason: reason))
    }

    /// Visit sites in the model's order and choose one physical move at the first ready site.
    mutating func take(_ machine: Machine, deferringLinked: Bool = false) throws -> (number: Int, taken: Outcome)? {
        let picker = picker, services = services
        let previous = taken
        let oldest = Machine._requiresOldestFirst
        let bindings: [(number: Int, binding: Machine.Action?)]?
        let count: Int
        var deferred = held
        if let system = machine as? any ScheduledSystem {
            // The same layout supplies the roles, addresses and physical site count.
            let changing = oldest && !type(of: system).hasFixedShape
            let roster = system.schedulingLayout(identifying: changing)
            if changing { schedule.reconcile(roster.addresses) }
            if deferringLinked { for runner in roster.runners { deferred.formUnion(runner.steps) } }
            count = roster.count
            bindings = nil
        } else {
            let sites = try machine._liveSites()
            count = sites.count
            bindings = sites
        }
        return try execution.next(count: count, order: &schedule.positions, oldestFirst: oldest) { position, admitted -> Outcome? in
            let (number, binding) = bindings?[position - 1] ?? (position, nil)
            guard !deferred.contains(number) else { return nil }
            let before = machine.snapshot
            func outcomes() throws -> [Outcome] {
                try Self.live(picking: nil) {
                    if let binding { return try machine._liveTurnOutcomes([binding], services: services) }
                    return try machine._liveInsideOutcomes(number, services: services)
                }
            }
            let (attempts, replies) = try services?.reading(number, outcomes) ?? (outcomes(), [])
            let moves = attempts.filter {
                SystemScheduling.isMove(changed: $0.machine.snapshot != before, said: !replies.isEmpty || !$0.requests.isEmpty)
            }
            guard !moves.isEmpty else { return nil }
            guard admitted else { throw MachineRunError.stillRunning(steps: previous) }
            let result = try Self.pick(moves, using: picker)
            services?.taken(replies)
            return result
        }
    }

    /// The one run loop every way of running a model shares: the machine's `send`, a session's `send` and
    /// `MachineActor`. It takes `input` as one step (no input: a startup run of inside steps only), then the inside
    /// steps the model picks until none can run. After each step that made outputs it calls `deliver` with them, in
    /// order, and the machine after that step. `committed` counts the steps taken, so a caller can tell an error
    /// before any step (nothing changed) from one after (the steps taken stand). After an error `machine` holds the
    /// state after its last step.
    static func run(_ machine: inout Machine, input: Machine.Action?, committed: inout Int,
                    services: ServiceCalls? = nil, picking picker: ChoicePicker? = nil, guarded: Bool = true,
                    admitted: Bool = false, everyStep: Bool = false,
                    deliver: ([Machine.Output], Machine) throws -> Void) throws {
        var schedule = _TurnOrder()
        try run(&machine, input: input, committed: &committed, schedule: &schedule, services: services,
                picking: picker, guarded: guarded, admitted: admitted, everyStep: everyStep, deliver: deliver)
    }

    static func run(_ machine: inout Machine, input: Machine.Action?, committed: inout Int, schedule: inout _TurnOrder,
                    services: ServiceCalls? = nil, picking picker: ChoicePicker? = nil, guarded: Bool = true,
                    admitted: Bool = false, everyStep: Bool = false,
                    deliver: ([Machine.Output], Machine) throws -> Void) throws {
        // An action that is a step inside the model is refused before anything runs, so a refused send changes nothing.
        if let input, !Machine._isInput(input) {
            throw Machine._notAnInput(input)
        }
        // An application run must supply the service capability before the
        // model is loaded. A refused send cannot even begin a turn.
        if services == nil, picker != nil, (Machine.self as? any ActorMachine.Type)?.needsGateway == true {
            throw ServiceWithoutGateway(call: "\(Machine.self)")
        }
        try ChoicePicker.$current.withValue(picker) {
            try machine._liveRunOnModel(input, services: services, admitted: admitted, everyStep: everyStep, guarded: guarded,
                                        committed: &committed, schedule: &schedule, deliver: deliver)
        }
    }

    /// The input and binding operations of a live value that owns its transport.
    static func bindings(_ machine: inout Machine, input: Machine.Action?, services: ServiceCalls?, admitted: Bool, everyStep: Bool, guarded: Bool,
                         committed: inout Int, schedule: inout _TurnOrder, deliver: ([Machine.Output], Machine) throws -> Void) throws {
        var run = MachineRun<Machine>(picking: ChoicePicker.picking, services: services,
                                      guarded: guarded)
        if Machine._requiresOldestFirst { run.schedule = schedule }
        defer { schedule = run.schedule }
        var refusal = RefusalReasons.unexplained
        var requests: [TransitionEffectObservation] = []
        func install(_ taken: Outcome) {
            machine = taken.machine
            requests = taken.requests
        }
        let accepted = try LiveExecution.drive(input: input != nil, committed: &committed) { demand in
            guard let input else { throw ExplorationError.configurationMismatch }
            do {
                try install(run.input(input, to: machine))
                return .moved
            } catch GeneratedMachineError.noMatchingSuccessor(let reason) {
                refusal = reason
                if !admitted, demand == .offer, try machine._liveInputWaitsForQuiet(input) { return .waiting }
                return .quiet
            }
        } turn: { _ in
            guard let step = try run.take(machine, deferringLinked: admitted) else { return .quiet }
            install(step.taken)
            return .moved
        } publish: {
            let outputs = try requests.map(Machine._liveOutput)
            if everyStep || !outputs.isEmpty { try deliver(outputs, machine) }
        }
        guard accepted else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusal) }
    }

    /// The outcome of a step the run takes: its one outcome, or a random one of several when the run picks.
    /// Each choice point picks on its own, so several outcomes are left only where a step offers them some other way.
    static func pick(_ outcomes: [Outcome], using picker: ChoicePicker?,
                     missing: GeneratedMachineError = .noMatchingSuccessor(reason: RefusalReasons.unexplained)) throws -> Outcome {
        if let picker, outcomes.count > 1 {
            return outcomes[picker.index(below: outcomes.count)]
        }
        return try _singleNativeOutcome(outcomes, missing: missing, ambiguous: .ambiguousAction)
    }
}

extension LiveExecution {
    /// Synchronously commit and publish a single response before the next request.
    static func drive(input: Bool, committed: inout Int, offer: (Demand) throws -> Response,
                      turn: (Demand) throws -> Response, publish: () throws -> Void) rethrows -> Bool {
        var demand: Demand = input ? .offer : .settle
        while true {
            let response: Response
            switch demand {
            case .finished: return true
            case .refused: return false
            case .offer, .retry: response = try offer(demand)
            case .firstTurn, .drain, .settle: response = try turn(demand)
            }
            if response == .moved {
                committed += 1
                try publish()
            }
            demand = following(demand, response)
        }
    }

    /// Ask for one binding at a time in the model's order. A successful turn
    /// spends its budget only once, whether it ran on a value or a wire.
    mutating func next<Result>(count: Int, order: inout [Int], oldestFirst: Bool = false,
                               attempt: (Int, Bool) throws -> Result?) throws -> (number: Int, taken: Result)? {
        if order.count != count { order = SystemScheduling.firstOrder(count: count) }
        guard count > 0 else { return nil }
        if phase == .idle { try begin(inDomain: true) }
        let admitted = Self.stepAdmission(steps: committed, limit: stepLimit, cancelled: false) == .admit
        for position in SystemScheduling.tryingOrder(order: order, oldestFirst: oldestFirst) {
            guard let result = try attempt(position, admitted) else { continue }
            guard admitted else { throw MachineRunError.stillRunning(steps: committed) }
            try commit()
            order = Scheduler.afterRunning(position, in: order)
            return (position, result)
        }
        return nil
    }
}

extension LiveMachine {
    /// A model with no busy rule takes or refuses an input as it stands.
    @_documentation(visibility: internal)
    public func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool { false }

    @_documentation(visibility: internal)
    public static func _notAnInput(_ action: Action) -> any Error {
        GeneratedMachineError.noMatchingSuccessor(reason: "\(action) is a step inside the model, not an input")
    }

    /// A model without `@Linked` members: its own actor takes every inside step.
    @_documentation(visibility: internal)
    public static var _liveLinkedRunners: [Set<Int>] { [] }

    @_documentation(visibility: internal)
    public static func _sentByHolder(_ action: Action) -> Bool { false }

    @_documentation(visibility: internal)
    public mutating func _liveRunOnModel(_ action: Action?, services: ServiceCalls?, admitted: Bool, everyStep: Bool, guarded: Bool,
                                         committed: inout Int, schedule: inout _TurnOrder,
                                         deliver: ([Output], Self) throws -> Void) throws {
        try MachineRun.bindings(&self, input: action, services: services, admitted: admitted, everyStep: everyStep, guarded: guarded,
                                committed: &committed, schedule: &schedule, deliver: deliver)
    }

    /// A machine with no process population: each inside step is one member's.
    @_documentation(visibility: internal)
    public func _liveSites() throws -> [(number: Int, binding: Action?)] {
        (1..<(MachineRun<Self>.insideStepCount(of: self) + 1)).map { ($0, nil) }
    }

    /// Takes the input `action`, then the inside steps the model picks until none can run, and returns the outputs
    /// that left the model, in the order its steps made them. A `#oneOf` with several values takes one at random.
    /// After an error the machine holds the state after its last step.
    @discardableResult
    public mutating func send(_ action: Action) throws -> [Output] {
        var generator = SystemRandomNumberGenerator()
        return try send(action, using: &generator)
    }

    /// Takes the input `action` as `send(_:)` does, with `generator` as the source of its random picks. A seeded
    /// generator takes the same steps from the same state each time.
    @discardableResult
    public mutating func send(_ action: Action, using generator: inout some RandomNumberGenerator) throws -> [Output] {
        try send(action, picking: ChoicePicker(using: &generator))
    }

    /// Takes the input `action` as `send(_:)` does, but a step with several outcomes throws
    /// `GeneratedMachineError.ambiguousAction`, and the run has no step guard: the checker runs its own engine models
    /// this way. Each engine model's check proves that its runs end, and a run's length grows with the graph it is
    /// given, so no fixed guard fits it.
    @discardableResult
    package mutating func sendTakingOnlyOutcome(_ action: Action) throws -> [Output] {
        try send(action, picking: nil, guarded: false)
    }

    private mutating func send(_ action: Action, picking picker: ChoicePicker?, guarded: Bool = true) throws -> [Output] {
        guard !Self._sentByHolder(action) else { throw MachineRunError.sentByHolder }
        var outputs: [Output] = []
        var committed = 0
        try MachineRun.run(&self, input: action, committed: &committed, picking: picker, guarded: guarded) { made, _ in
            outputs += made
        }
        return outputs
    }

    /// Connects the machine to `receive` on the caller's actor. Each `send` of the session delivers each output right
    /// after the step that made it, with the model's state at that moment. The caller must be on an actor: code with
    /// no actor does not compile.
    public func connect(_ receive: @escaping (Output, LiveState) -> Void,
                        isolation: isolated any Actor = #isolation) -> MachineSession<Self> {
        MachineSession(machine: self, receive: receive)
    }
}

extension StateMachine {
    /// Distinct results are the live picker's domain. The checker receives
    /// every physical occurrence through the same producer.
    @_documentation(visibility: internal)
    public func _liveTurnOutcomes(_ candidates: [Action], services: ServiceCalls? = nil) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var seen: Set<Identity> = []
        var outcomes: [(machine: Self, requests: [TransitionEffectObservation])] = []
        let bind = try services?.binding(for: Self.self)
        var source = self
        try bind?(&source, services)
        for action in candidates {
            try source.visitOutcomes(for: action) { event in
                guard case .step(let step) = event else { return true }
                var successor = step.successor
                try bind?(&successor, nil)
                if seen.insert(successor.snapshot).inserted {
                    outcomes.append((successor, step.outputs))
                }
                return true
            }
        }
        return outcomes
    }
}

/// A machine connected to an application's handler, on the actor that connected it.
///
/// A session is not `Sendable`, and neither is its handler: both stay on the actor that made them. A handler is
/// synchronous. It must not call `send` itself: a send made while the session is running throws
/// `MachineRunError.sendInsideHandler` and changes nothing, as `LiveExecution.sessionAdmission` decides. To continue on
/// another actor, `close()` the session, read `machine` (a `Sendable` value) and connect it there.
@Observable
public final class MachineSession<Machine: LiveMachine> {
    public typealias Receive = (Machine.Output, Machine.LiveState) -> Void

    /// The machine after the last step the session took.
    public private(set) var machine: Machine
    @ObservationIgnored private var receive: Receive?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var schedule = _TurnOrder()

    init(machine: Machine, receive: @escaping Receive) {
        self.machine = machine
        self.receive = receive
    }

    /// Takes the input `action`, then the inside steps the model picks until none can run. After each step it hands
    /// each output of the step to the handler, in order, with the state after the step. A `#oneOf` with several values
    /// takes one at random. A closed session throws `CancellationError` and changes nothing.
    public func send(_ action: Machine.Action) throws {
        var generator = SystemRandomNumberGenerator()
        try send(action, using: &generator)
    }

    /// Takes the input `action` as `send(_:)` does, with `generator` as the source of its random picks.
    public func send(_ action: Machine.Action, using generator: inout some RandomNumberGenerator) throws {
        switch LiveExecution.sessionAdmission(connected: receive != nil, running: running) {
        case .closed: throw CancellationError()
        case .reentrant: throw MachineRunError.sendInsideHandler
        case .admit: break
        }
        guard let receive else { preconditionFailure("The session has no handler.") }
        guard !Machine._sentByHolder(action) else { throw MachineRunError.sentByHolder }
        running = true
        defer { running = false }
        // The run works on a copy, so a handler may read `machine`, which is already the machine after its step.
        var current = machine
        defer { machine = current }
        var committed = 0
        try MachineRun.run(&current, input: action, committed: &committed, schedule: &schedule,
                           picking: ChoicePicker(using: &generator)) { outputs, after in
            machine = after
            let state = try after._liveState
            for output in outputs { receive(output, state) }
        }
    }

    /// Ends the session. Every later send throws `CancellationError` and changes nothing. A send that is running
    /// still takes its steps and delivers their outputs. `machine` stays readable.
    public func close() {
        receive = nil
    }
}

@available(*, unavailable)
extension MachineSession: Sendable {}
