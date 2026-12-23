import Observation

// The one way an application runs a model, with members or without: the system machine's run. A model is a box with
// inputs (its actions), inside steps (the turns of its process; for a model with members, the deliveries on its wires
// and its members' inside steps) and outputs (what leaves the top: its own effects and its members' passed-through
// effects). A single model is a system of one box.
//
//     var machine = try Home.Machine.makeMachine()
//     let outputs = try machine.send(.press)
//
//     let session = machine.connect { output, state in
//         switch output { case .ring: bell.ring() ; case .show(let level): display.show(level) }
//     }
//     try session.send(.press)
//
// One `send` is one run: the input as one step, then the inside steps the engine model `SystemScheduling` picks, one
// at a time, until none can run. Every decision is the model's: which inside step runs next (`nextToRun`), when a run
// takes an input (`takesInput`) and how many inside steps it may take (`continuesRun`). This file carries out its
// answers and nothing else.
//
// A step whose `try #oneOf(values)` has several values takes one at random, as `values.randomElement()` would, and
// skips a value that a later `#when` refuses. The check tried every value, so the pick is always a step the check
// took. `send(_:using:)` takes the generator, as Swift's `randomElement(using:)` does, so a test can repeat a run.

/// A machine an application runs: the generated machine of a model, or the `SystemMachine` of a model with members.
/// `@TLAModel` gives the conformance; the library gives `send(_:)` and `connect(_:isolation:)`.
public protocol LiveMachine: StateMachine {
    /// What leaves the model: its `@Outputs` enum, or, for a model with members, the generated `Output` enum.
    associatedtype Output
    /// The state a handler gets with an output: the model's state right after the step that made it.
    associatedtype LiveState
    /// The number of the model's inside steps, numbered from 1.
    @_documentation(visibility: internal)
    static var _liveInsideStepCount: Int { get }
    /// The inside steps that each `@Linked` member's actor takes, one set for each linked member at any depth: the
    /// messages arriving at its door and its own inside steps. A `MachineActor` leaves them to those actors; a `send` on
    /// a value takes them in its run.
    @_documentation(visibility: internal)
    static var _liveLinkedRunners: [Set<Int>] { get }
    /// The outcomes of the input `action` as one step: the machine after it, and the requests that left the model.
    @_documentation(visibility: internal)
    func _liveInputOutcomes(_ action: Action) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    /// The outcomes of the inside step `number`: none when it cannot run.
    @_documentation(visibility: internal)
    func _liveInsideOutcomes(_ number: Int) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    /// The outcomes of the inside step `number`, one list for each member of the process population whose turn it is,
    /// in a fixed order: an empty list for a member that cannot run. Each member's turn is an inside step of its own.
    @_documentation(visibility: internal)
    func _liveMemberOutcomes(_ number: Int) throws -> [[(machine: Self, requests: [TransitionEffectObservation])]]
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
}

/// One run of a machine: its input, then the inside steps `SystemScheduling` picks until none can run.
struct MachineRun<Machine: LiveMachine> {
    typealias Outcome = (machine: Machine, requests: [TransitionEffectObservation])

    /// The scheduler's order: every inside step once, the one that ran longest ago first. A process population has
    /// one inside step for each turn of each member, in the order of `_liveMemberOutcomes`.
    private(set) var order: [Int]
    /// The inside steps the run has taken.
    private(set) var taken = 0
    /// The inside steps this run leaves alone: in a `MachineActor`, those another actor takes.
    var held: Set<Int>
    /// Where the run's random picks come from. Nil: a step with several outcomes throws
    /// `GeneratedMachineError.ambiguousAction`, as the checker runs its own engine models, so a check gives the same
    /// report every time.
    let picker: ChoicePicker?
    /// The requests the model's processes send to services, and the replies. A service call's step waits until its
    /// reply is here; a machine with no gateway never gets one.
    let services: ServiceCalls

    init(holding held: Set<Int> = [], picking picker: ChoicePicker? = nil, services: ServiceCalls = ServiceCalls()) {
        order = SystemScheduling.firstOrder(count: Machine._liveInsideStepCount)
        self.held = held
        self.picker = picker
        self.services = services
    }

    /// The input `action` as one step from `machine`. When it has no outcome, the error says why.
    func input(_ action: Machine.Action, to machine: Machine) throws -> Outcome {
        let (outcomes, reason) = try RefusalReasons.collecting {
            try ChoicePicker.$current.withValue(picker) { try machine._liveInputOutcomes(action) }
        }
        return try pick(outcomes, missing: .noMatchingSuccessor(reason: reason))
    }

    /// The inside step the model picks from `machine`, with its number, or nil when none can run.
    mutating func next(after machine: Machine) throws -> (number: Int, outcome: Outcome)? {
        let count = (machine as? any ScheduledSystem)?.layout.count ?? Machine._liveInsideStepCount
        let services = services
        var steps: [Int] = []
        let inside = try ServiceCalls.$current.withValue(services) {
            try (0..<count).flatMap { number -> [[Outcome]] in
                services.reading(number + 1)
                let outcomes = try ChoicePicker.$current.withValue(picker) { try machine._liveMemberOutcomes(number + 1) }
                steps += outcomes.map { _ in number + 1 }
                return held.contains(number + 1) ? outcomes.map { _ in [] } : outcomes
            }
        }
        // The members of a population are those of the machine's configuration, so their number is known here.
        if order.count != inside.count { order = SystemScheduling.firstOrder(count: inside.count) }
        let enabled = inside.indices.filter { !inside[$0].isEmpty }.map { $0 + 1 }
        // Every wire is weakly fair: the running model takes the steps round robin.
        let chosen = SystemScheduling.nextToRun(order: order, enabled: enabled, oldestFirst: false)
        guard chosen != 0 else { return nil }
        guard SystemScheduling.continuesRun(taken: taken) else { throw MachineRunError.stillRunning(steps: taken) }
        let outcome = try pick(inside[chosen - 1], missing: .noMatchingSuccessor(reason: RefusalReasons.unexplained))
        services.taken(steps[chosen - 1])
        order = SystemScheduling.afterRunning(chosen, in: order)
        taken += 1
        return (number: chosen, outcome: outcome)
    }

    /// The one run loop every way of running a model shares: the machine's `send`, a session's `send` and
    /// `MachineActor`. It takes `input` as one step (no input: a startup run of inside steps only), then the inside
    /// steps the model picks until none can run. After each step that made outputs it calls `deliver` with them, in
    /// order, and the machine after that step. `committed` counts the steps taken, so a caller can tell an error
    /// before any step (nothing changed) from one after (the steps taken stand). After an error `machine` holds the
    /// state after its last step.
    static func run(_ machine: inout Machine, input: Machine.Action?, committed: inout Int, holding held: Set<Int> = [],
                    picking picker: ChoicePicker? = nil, deliver: ([Machine.Output], Machine) throws -> Void) throws {
        var run = MachineRun<Machine>(holding: held, picking: picker)
        var step: Outcome?
        if let input {
            step = try run.input(input, to: machine)
        } else {
            step = try run.next(after: machine)?.outcome
        }
        while let taken = step {
            let outputs = try taken.requests.map(Machine._liveOutput)
            machine = taken.machine
            committed += 1
            if !outputs.isEmpty { try deliver(outputs, machine) }
            step = try run.next(after: machine)?.outcome
        }
    }

    /// The outcome of a step the run takes: its one outcome, or a random one of several when the run picks.
    /// Each choice point picks on its own, so several outcomes are left only where a step offers them some other way.
    func pick(_ outcomes: [Outcome], missing: GeneratedMachineError) throws -> Outcome {
        switch OutcomeDispatch.classify(successes: outcomes.count, failures: 0) {
        case .missing: throw missing
        case .one: return outcomes[0]
        case .ambiguous:
            guard let picker else { throw GeneratedMachineError.ambiguousAction }
            return outcomes[picker.index(below: outcomes.count)]
        case .failed: preconditionFailure("The supplied outcomes have no failure.")
        }
    }

    /// The one outcome of a step the checker takes, as a trace records it.
    static func only(_ outcomes: [Outcome]) throws -> Outcome {
        try _singleNativeOutcome(outcomes, missing: .noMatchingSuccessor(reason: RefusalReasons.unexplained), ambiguous: .ambiguousAction)
    }
}

extension LiveMachine {
    /// A model without `@Linked` members: its own actor takes every inside step.
    @_documentation(visibility: internal)
    public static var _liveLinkedRunners: [Set<Int>] { [] }

    /// A machine with no process population: each inside step is one member's.
    @_documentation(visibility: internal)
    public func _liveMemberOutcomes(_ number: Int) throws -> [[(machine: Self, requests: [TransitionEffectObservation])]] {
        [try _liveInsideOutcomes(number)]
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
    /// `GeneratedMachineError.ambiguousAction`: the checker runs its own engine models this way.
    @discardableResult
    mutating func sendTakingOnlyOutcome(_ action: Action) throws -> [Output] {
        try send(action, picking: nil)
    }

    private mutating func send(_ action: Action, picking picker: ChoicePicker?) throws -> [Output] {
        var outputs: [Output] = []
        var committed = 0
        try MachineRun.run(&self, input: action, committed: &committed, picking: picker) { made, _ in outputs += made }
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
    /// The outcomes of one turn of the model's process: each step of each candidate that `isTurn` selects, with the
    /// requests `requests` reads from the machine after it. Equal outcomes count once.
    @_documentation(visibility: internal)
    public func _liveTurnOutcomes(_ isTurn: (Action) -> Bool, requests: (Self) throws -> [TransitionEffectObservation])
        throws -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var context = CheckingContext(registers: try initialCheckingRegisters())
        var seen: Set<Snapshot> = []
        var outcomes: [(machine: Self, requests: [TransitionEffectObservation])] = []
        for candidate in try actionCandidates() where isTurn(candidate) {
            _ = try visitSuccessors(for: candidate, checking: &context) { next in
                if seen.insert(next.snapshot).inserted { outcomes.append((machine: next, requests: try requests(next))) }
                return true
            }
        }
        return outcomes
    }

    /// The outcomes of one turn of the model's process for each candidate that `isTurn` selects, one list for each
    /// candidate, in the order of `actionCandidates()`: a candidate is one member of the population.
    @_documentation(visibility: internal)
    public func _liveTurnOutcomesByMember(_ isTurn: (Action) -> Bool,
                                          requests: (Self) throws -> [TransitionEffectObservation])
        throws -> [[(machine: Self, requests: [TransitionEffectObservation])]] {
        try actionCandidates().filter(isTurn).map { member in
            try _liveTurnOutcomes({ $0 == member }, requests: requests)
        }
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
        running = true
        defer { running = false }
        // The run works on a copy, so a handler may read `machine`, which is already the machine after its step.
        var current = machine
        defer { machine = current }
        var committed = 0
        try MachineRun.run(&current, input: action, committed: &committed,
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
