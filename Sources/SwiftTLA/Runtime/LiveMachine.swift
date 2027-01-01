import Observation

// The one way an application runs a model, with members or without: the system machine's run. A model is a box with
// inputs (its actions), inside steps (the turns of its process; for a model with members, the deliveries on its wires
// and its members' inside steps) and outputs (the effects of the top-level model).
//
//     var machine = try Home(configuredWith: .init())
//     let outputs = try machine.send(.press)
//
//     let session = machine.connect { output, state in
//         switch output { case .ring: bell.ring() ; case .show(let level): display.show(level) }
//     }
//     try session.send(.press)
//
// A send commits one input and its internal turns. LiveExecution decides when to settle
// and when to finish. SystemScheduling orders the concrete sites in each turn.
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

/// The turn order a machine carries between runs. Oldest-first keeps strong fairness only if the order outlives one
/// input, so every run starts from the order the machine's last run left, whether the app runs it with `send`, a
/// session or an actor. It is not state: `==` and the check never read it.
@_documentation(visibility: internal)
public struct _TurnMemory: Sendable {
    fileprivate var order: [Int] = []
    fileprivate var sites: [_OwnedTurn?] = []

    public init() {}

    fileprivate init(order: [Int], sites: [_OwnedTurn?]) {
        self.order = order
        self.sites = sites
    }
}

/// The single writer's order for one run or one actor's life. It starts from the order the machine carries and
/// leaves its order on the machine after each run. Fixed sites need no address map.
@_documentation(visibility: internal)
public struct _TurnOrder: Sendable {
    var execution: LiveExecution
    private var previous: [_OwnedTurn?]

    init(guarded: Bool = true, resuming memory: _TurnMemory = _TurnMemory()) {
        execution = LiveExecution(stepLimit: guarded ? SystemScheduling.maximumInsideSteps() : Int.max)
        previous = memory.sites
        guard !memory.order.isEmpty else { return }
        // Reach the remembered order through LiveExecution's own transitions, from its idle start.
        do {
            try execution.begin(inDomain: true)
            try execution.prepare(count: memory.order.count, previous: memory.order)
            try execution.finish()
        } catch {
            preconditionFailure("An idle run refused its remembered order: \(error)")
        }
    }

    var memory: _TurnMemory { _TurnMemory(order: execution.scheduler.order, sites: previous) }

    mutating func reconcile(_ sites: [_OwnedTurn?]) throws {
        guard previous != sites else { return }
        // Translate old positions to current names. Zero denotes a departed
        // site and never appears in the one-based list of present positions.
        var current: [_OwnedTurn: Int] = [:]
        for (index, site) in sites.enumerated() {
            if let site { current[site] = index + 1 }
        }
        let translated = execution.scheduler.order.map { position in
            previous[position - 1].flatMap { current[$0] } ?? 0
        }
        try execution.prepare(count: sites.count, previous: translated)
        previous = sites
    }
}

/// A machine an application runs: the generated machine of a model, or the `SystemSnapshot` of a model with members.
/// `@TLAModel` gives the conformance; the library gives `send(_:)` and `connect(_:isolation:)`.
public protocol LiveMachine: StateMachine, _TurnScheduling {
    /// What leaves the model: its `@Outputs` enum, or, for a model with members, the generated `Output` enum.
    associatedtype Output
    /// The state a handler gets with an output: the model's state right after the step that made it.
    associatedtype LiveState
    /// The error a send of `action`, which is not an input, throws.
    @_documentation(visibility: internal)
    static func _notAnInput(_ action: Action) -> any Error
    /// Whether `action` takes a value only the model's holder sends. Such an action runs only inside its holder, which
    /// calls the author's method itself; sent from outside, it is refused, since no check covered it there.
    @_documentation(visibility: internal)
    static func _sentByHolder(_ action: Action) -> Bool
    /// Execute on this value. A refusal throws before the next operation is requested.
    @_documentation(visibility: internal)
    mutating func _liveRunOnModel(_ action: Action?, cursor: _AuthoredCursor, services: ServiceCalls?, admitted: Bool, everyStep: Bool,
                                  schedule: inout _TurnOrder,
                                  deliver: ([Output], Self) throws -> Void) throws
    /// The turn order the machine's last run left (`_TurnMemory`). `@TLAModel` stores it on the model.
    @_documentation(visibility: internal)
    var _swiftTLATurns: _TurnMemory { get set }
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

    /// Where the run's random picks come from. Nil: a step with several outcomes throws
    /// `GeneratedMachineError.ambiguousAction`, as the checker runs its own engine models, so a check gives the same
    /// report every time.
    let picker: ChoicePicker?
    /// Mounted members use the supplied gateway for synchronous requests.
    /// Only standalone service callers can suspend for an asynchronous reply.
    let services: ServiceCalls?

    init(picking picker: ChoicePicker? = nil, services: ServiceCalls? = nil) {
        self.picker = picker
        self.services = services
    }

    /// The binding producer owns backtracking. The scheduler accepts one move
    /// and commits the picker's draws only when that move can be published.
    static func pick(using picker: ChoicePicker?,
                     _ produce: (ChoicePicker?, (MachineStep<Machine>) throws -> Bool) throws -> Void) throws -> MachineStep<Machine>? {
        var selected: MachineStep<Machine>?
        if let picker {
            _ = try ChoicePicker.Attempts(picker).take { trial in
                try produce(trial) { selected = $0; return false }
                return selected != nil
            }
        } else {
            // A strict run rejects the choice point even if only one
            // alternative would have moved.
            try produce(nil) { step in
                guard selected == nil else { throw GeneratedMachineError.ambiguousAction }
                selected = step
                return true
            }
        }
        return selected
    }

    func input(_ action: Machine.Action, to machine: Machine, admitted: Bool = false) throws -> Outcome where Machine: ScheduledSystem {
        let refusals = RefusalReasons()
        let step = try Self.pick(using: picker) { trial, accept in
            try machine.visitLive(action, inputOnly: true, resuming: .init(picking: trial, refusals: refusals),
                                  services: services, admitted: admitted, accept)
        }
        guard let step else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusals.reason) }
        return (step.successor, step.outputs)
    }

    /// Visit sites in the model's order and choose one physical move at the first ready site.
    func take(_ machine: Machine, schedule: inout _TurnOrder, actorAdmission: Bool = false) throws -> (number: Int, taken: Outcome)? where Machine: ScheduledSystem {
        let previous = schedule.execution.committed
        let oldest = Machine._requiresOldestFirst
        let changing = oldest && !Machine.hasFixedShape
        let (row, roster) = machine.schedulingRow(identifying: changing)
        if changing { try schedule.reconcile(roster.addresses) }
        return try schedule.execution.next(count: roster.count, oldestFirst: oldest) { number, admitted -> Outcome? in
            guard AdmissionRules.eligible(number, actorAdmission: actorAdmission, runners: roster.runners) else { return nil }
            do {
                let move = try Self.pick(using: picker) { trial, accept in
                    try machine.visitSite(number, on: row, for: nil, resuming: .init(picking: trial),
                                          services: services, room: { true }) { event in
                        guard case .step(let move) = event, move.visible, move.movesActor(from: machine) else { return true }
                        guard admitted else { throw MachineRunError.stillRunning(steps: previous) }
                        return try accept(move)
                    }
                }
                guard let move else { return nil }
                return (move.successor, move.outputs)
            } catch let failure as MachineActionEvaluationFailure<Machine.Action> { throw failure.reason }
        }
    }

    /// The one run loop every way of running a model shares: the machine's `send`, a session's `send` and
    /// `MachineActor`. It takes `input` as one step (no input: a startup run of inside steps only), then the inside
    /// steps the model picks until none can run. After each step that made outputs it calls `deliver` with them, in
    /// order, and the machine after that step. After an error `machine` holds the state after its last step.
    /// A run with no actor or session around it starts from the order the machine's last run left.
    static func run(_ machine: inout Machine, input: Machine.Action?,
                    services: ServiceCalls? = nil, picking picker: ChoicePicker? = nil, guarded: Bool = true,
                    admitted: Bool = false, everyStep: Bool = false,
                    deliver: ([Machine.Output], Machine) throws -> Void) throws {
        var schedule = _TurnOrder(guarded: guarded, resuming: machine._swiftTLATurns)
        try run(&machine, input: input, schedule: &schedule, services: services,
                picking: picker, admitted: admitted, everyStep: everyStep, deliver: deliver)
    }

    /// The run leaves its turn order on the machine, so the next run, by any entry, starts from it.
    static func run(_ machine: inout Machine, input: Machine.Action?, schedule: inout _TurnOrder,
                    entry: _TurnOrder.Entry = .actor, services: ServiceCalls? = nil, picking picker: ChoicePicker? = nil,
                    admitted: Bool = false, everyStep: Bool = false,
                    deliver: ([Machine.Output], Machine) throws -> Void) throws {
        defer { machine._swiftTLATurns = schedule.memory }
        try schedule.withRun(entry) { active in
            // An action that is a step inside the model is refused before anything runs, so a refused send changes nothing.
            if let input, !Machine._isInput(input) {
                throw Machine._notAnInput(input)
            }
            // An application run must supply the service capability before the
            // model is loaded. A refused send cannot even begin a turn.
            if services == nil, picker != nil, (Machine.self as? any ActorMachine.Type)?.needsGateway == true {
                throw ServiceWithoutGateway(call: "\(Machine.self)")
            }
            try machine._liveRunOnModel(input, cursor: .init(picking: picker), services: services,
                                        admitted: admitted, everyStep: everyStep, schedule: &active, deliver: deliver)
        }
    }
}

extension SystemSnapshot {
    public static var _requiresOldestFirst: Bool {
        (Spec.Model.self as? any _TurnScheduling.Type)?._requiresOldestFirst == true
    }

    /// An owned root has the typed turns of the authored model. The same
    /// scheduler asks the mounted topology for turns when it has wires.
    public mutating func _liveRunOnModel(_ input: Action?, cursor: _AuthoredCursor, services: ServiceCalls?, admitted: Bool, everyStep: Bool, schedule: inout _TurnOrder,
                                         deliver: ([Spec.Output], Self) throws -> Void) throws {
        if let root = owned {
            let configuration = settings
            func execute<Model: _LinkedComposable>(_ model: Model) throws {
                guard Model.self == Spec.Model.self, Model._Input.self == Action.self, Model._Said.self == Spec.Output.self else {
                    throw ModelCompositionError.typeMismatch("live model, input and output", (Spec.Model, Action, Spec.Output).self,
                                                         (Model, Model._Input, Model._Said).self)
                }
                try _runOnModel(&self, input: input.map { $0 as! Model._Input }, cursor: cursor, admitted: admitted, everyStep: everyStep,
                                schedule: &schedule, services: services, loaded: model,
                                store: { Self(owned: $0, configuration: configuration) },
                                deliver: { try deliver($0 as! [Spec.Output], $1) })
            }
            return try execute(root)
        }
        let run = MachineRun<Self>(picking: cursor.picker, services: services)
        var refusal = RefusalReasons.unexplained
        var requests: [TransitionEffectObservation] = []
        func install(_ taken: MachineRun<Self>.Outcome) {
            self = taken.machine
            requests = taken.requests
        }
        let accepted = try schedule.drive(input: input) { input in
            do {
                try install(run.input(input, to: self, admitted: admitted))
                return true
            } catch GeneratedMachineError.noMatchingSuccessor(let reason) {
                refusal = reason
                return false
            }
        } turn: { active in
            guard let step = try run.take(self, schedule: &active, actorAdmission: admitted) else { return false }
            install(step.taken)
            return true
        } publish: {
            let outputs = try requests.map(Self._liveOutput)
            if everyStep || !outputs.isEmpty { try deliver(outputs, self) }
        }
        guard accepted else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusal) }
    }
}

extension _TurnOrder {
    enum Entry {
        case actor, session, drain, reply

        func failure(_ error: any Error) -> LiveExecution.Failure {
            switch self {
            case .actor: .actor
            case .session: .session
            case .drain: .drain
            case .reply: error is ServiceReplyOutsideDomain ? .invalidReply : .actor
            }
        }
    }

    /// Enclose loading as well as stepping so an early error never inherits the
    /// preceding run's commitment, even when no turn could be requested.
    mutating func withRun<Result>(_ entry: Entry, _ body: (inout Self) throws -> Result) throws -> Result {
        try execution.begin(inDomain: true)
        do {
            let result = try body(&self)
            try execution.finish()
            return result
        } catch {
            try execution.fail(cause: entry.failure(error))
            throw error
        }
    }

    /// An accepted input commits before its outputs leave. Internal turns already
    /// commit in next(), which alone spends the budget and rotates the roster.
    mutating func drive<Input>(
        input: Input?, offer: (Input) throws -> Bool,
        turn: (inout Self) throws -> Bool, publish: () throws -> Void,
        settle: (Bool) throws -> Void = { _ in }
    ) throws -> Bool {
        var settling = false
        do {
            var demand: LiveExecution.Demand = input != nil ? .offer : .settle
            while true {
                let moved: Bool
                switch demand {
                case .finished, .refused:
                    settling = true
                    try settle(execution.hasCommitted)
                    return demand == .finished
                case .offer:
                    guard let input else { throw LiveExecutionError.missingInput }
                    moved = try offer(input)
                    if moved { try execution.commitInput() }
                case .settle:
                    moved = try turn(&self)
                }
                if moved { try publish() }
                demand = LiveExecution.following(demand, moved: moved)
            }
        } catch {
            // Cleanup may also fail. Classify and report the original error.
            if !settling { try? settle(execution.hasCommitted) }
            throw error
        }
    }
}

enum LiveExecutionError: Error, Equatable {
    case missingInput
    case turnOutsideRun
}

extension LiveExecution {
    /// Ask for one binding at a time in the model's order. A successful turn
    /// spends its budget only once, whether it ran on a value or a wire.
    mutating func next<Result>(count: Int, oldestFirst: Bool = false,
                               attempt: (Int, Bool) throws -> Result?) throws -> (number: Int, taken: Result)? {
        guard phase == .running else { throw LiveExecutionError.turnOutsideRun }
        // Reset round-robin order at the first demand, when the current roster is known.
        let reset = !oldestFirst && committed == 0 && !prepared && !scheduler.order.isEmpty
        if reset || scheduler.order.count != count { try prepare(count: count, previous: []) }
        guard count > 0 else { return nil }
        let admitted = Self.stepAdmission(steps: committed, limit: stepLimit, cancelled: false) == .admit
        for position in SystemScheduling.tryingOrder(order: scheduler.order, oldestFirst: oldestFirst) {
            guard let result = try attempt(position, admitted) else { continue }
            guard admitted else { throw MachineRunError.stillRunning(steps: committed) }
            try commit(position: position)
            return (position, result)
        }
        return nil
    }
}

extension LiveMachine {
    @_documentation(visibility: internal)
    public static func _notAnInput(_ action: Action) -> any Error {
        GeneratedMachineError.noMatchingSuccessor(reason: "\(action) is a step inside the model, not an input")
    }

    @_documentation(visibility: internal)
    public static func _sentByHolder(_ action: Action) -> Bool { false }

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
        try MachineRun.run(&self, input: action, picking: picker, guarded: guarded) { made, _ in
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
    @ObservationIgnored private var schedule: _TurnOrder

    init(machine: Machine, receive: @escaping Receive) {
        self.machine = machine
        self.receive = receive
        schedule = _TurnOrder(resuming: machine._swiftTLATurns)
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
        try MachineRun.run(&current, input: action, schedule: &schedule, entry: .session,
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
