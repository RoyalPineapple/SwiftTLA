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
    /// Whether `action` is an input, not one of the model's inside steps. An inside step named as an input is refused
    /// without running anything.
    @_documentation(visibility: internal)
    static func _isInput(_ action: Action) -> Bool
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
    func _liveInputOutcomes(_ action: Action) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    /// Whether the input `action` has an outcome from this state and only waits because the model is busy: one of its
    /// inside steps can still run (`SystemMachine`'s busy rule), such as a member's startup steps before any run.
    @_documentation(visibility: internal)
    func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool
    /// The outcomes of the inside step `number`: none when it cannot run.
    @_documentation(visibility: internal)
    func _liveInsideOutcomes(_ number: Int) throws -> [(machine: Self, requests: [TransitionEffectObservation])]
    /// A process population has a scheduled position for each binding, even
    /// when that member is disabled. Listing positions never runs a step.
    @_documentation(visibility: internal)
    func _liveSites() throws -> [(number: Int, binding: Action?)]
    /// Takes the inside step `number` in place when the compiler lets it run so: true when it moved, false when it cannot
    /// run here or it stuttered, changing nothing and saying nothing (the machine is unchanged either way), nil when the step runs on a copy, through `_liveInsideOutcomes`. A step that
    /// runs in place makes no request.
    @_documentation(visibility: internal)
    mutating func _liveTakeInPlace(_ number: Int) throws -> Bool?
    /// Runs the input `action`, if any, and the inside steps after it on the author's struct, through the one model
    /// protocol (`_runOnModel`). Only the actor has already checked the external domain. False, with
    /// nothing changed, when the machine cannot run on its struct. A refused input throws.
    @_documentation(visibility: internal)
    mutating func _liveRunOnModel(_ action: Action?, admitted: Bool, everyStep: Bool, guarded: Bool, committed: inout Int,
                                  deliver: ([Output], Self) throws -> Void) throws -> Bool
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

/// One run of a machine: its input, then the inside steps `SystemScheduling` picks until none can run.
struct MachineRun<Machine: LiveMachine> {
    typealias Outcome = (machine: Machine, requests: [TransitionEffectObservation])

    /// The scheduler's order: every inside step once, the one that ran longest ago first. A process population has
    /// one inside step for each turn of each member, in binding order.
    fileprivate(set) var order: [Int]
    /// The inside steps the run has taken.
    var taken: Int { execution.committed }
    /// The inside steps this run leaves alone: for an inbox run, the deferred deliveries.
    var held: Set<Int>
    /// Where the run's random picks come from. Nil: a step with several outcomes throws
    /// `GeneratedMachineError.ambiguousAction`, as the checker runs its own engine models, so a check gives the same
    /// report every time.
    let picker: ChoicePicker?
    /// The requests the model's processes send to services, and the replies. A service call's step waits until its
    /// reply is here; a machine with no gateway never gets one.
    let services: ServiceCalls
    /// Whether the run stops at the step guard (`SystemScheduling.continuesRun`): every run of an application's model
    /// does. The library's own runs of its engine models do not.
    private var execution: LiveExecution

    init(holding held: Set<Int> = [], picking picker: ChoicePicker? = nil, services: ServiceCalls = ServiceCalls(),
         guarded: Bool = true) {
        // The first take already builds the order from the actual populations.
        // Asking the type here would also build a layout for the empty system.
        order = []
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
            try live { try machine._liveInputOutcomes(action) }
        }
        return try Self.pick(outcomes, using: picker, missing: .noMatchingSuccessor(reason: reason))
    }

    /// A step the run took: on a copy, with the machine after it and the requests that left the model, or in place on
    /// the run's machine, with no request.
    enum Taken {
        case copy(Outcome)
        case inPlace
    }

    /// Takes the inside step the model picks from `machine`, and returns it with its number, or nil when none can run.
    /// It asks the steps in the model's trying order and stops at the first that can run. A step the compiler lets run
    /// in place runs on `machine` (`LiveMachine._liveTakeInPlace`); any other is computed on a copy, and the caller
    /// stores the machine after it.
    mutating func take(_ machine: inout Machine) throws -> (number: Int, taken: Taken)? {
        try ServiceCalls.$current.withValue(services) {
            let sites = try machine._liveSites()
            let held = held, picker = picker, services = services
            let previous = taken
            return try execution.next(count: sites.count, order: &order) { position, admitted -> Taken? in
                let (number, binding) = sites[position - 1]
                guard !held.contains(number) else { return nil }
                services.reading(number)
                let read = services.answersRead
                let result: Taken
                if binding == nil, admitted, let ran = try machine._liveTakeInPlace(number) {
                    guard ran || services.answersRead > read else { return nil }
                    result = .inPlace
                } else {
                    let before = machine.snapshot
                    let outcomes = try Self.live(picking: nil) {
                        if let binding { return try machine._liveTurnOutcomes([binding]) }
                        return try machine._liveInsideOutcomes(number)
                    }
                    let heard = services.answersRead > read
                    let moves = outcomes.filter {
                        SystemScheduling.isMove(changed: $0.machine.snapshot != before, said: heard || !$0.requests.isEmpty)
                    }
                    guard !moves.isEmpty else { return nil }
                    guard admitted else { throw MachineRunError.stillRunning(steps: previous) }
                    result = .copy(try Self.pick(moves, using: picker))
                }
                services.taken(number)
                return result
            }
        }
    }

    /// The one run loop every way of running a model shares: the machine's `send`, a session's `send` and
    /// `MachineActor`. It takes `input` as one step (no input: a startup run of inside steps only), then the inside
    /// steps the model picks until none can run. After each step that made outputs it calls `deliver` with them, in
    /// order, and the machine after that step. `committed` counts the steps taken, so a caller can tell an error
    /// before any step (nothing changed) from one after (the steps taken stand). After an error `machine` holds the
    /// state after its last step.
    static func run(_ machine: inout Machine, input: Machine.Action?, committed: inout Int, holding held: Set<Int> = [],
                    picking picker: ChoicePicker? = nil, guarded: Bool = true,
                    admitted: Bool = false, everyStep: Bool = false,
                    deliver: ([Machine.Output], Machine) throws -> Void) throws {
        // An action that is a step inside the model is refused before anything runs, so a refused send changes nothing.
        if let input, !Machine._isInput(input) {
            throw Machine._notAnInput(input)
        }
        // A model that runs on its own struct (`_runOnModel`) takes the whole run there: a single model, and a holder
        // of `@Owned` members. A run without a picker, as the checker runs its engine models, stops there before a
        // step with several outcomes.
        if held.isEmpty,
           try ChoicePicker.$current.withValue(picker, operation: {
               try machine._liveRunOnModel(input, admitted: admitted, everyStep: everyStep, guarded: guarded,
                                           committed: &committed, deliver: deliver)
           }) { return }
        // Preserve the service answers supplied to this run.
        var run = MachineRun<Machine>(holding: held, picking: picker, services: ServiceCalls.current ?? ServiceCalls(),
                                      guarded: guarded)
        if let input {
            // An actor's admitted input may refuse while work is in flight. It must leave the
            // message pending for the scheduled run, without silently taking it before refusal.
            let step: Taken
            if admitted {
                step = .copy(try run.input(input, to: machine))
            } else {
                step = try run.inputWhenQuiet(input, to: &machine, committed: &committed, deliver: deliver)
            }
            try finish(step, on: &machine, committed: &committed, everyStep: everyStep, deliver: deliver)
        }
        while true {
            // A commit can replace a copy and renumber the sites even when the count stays the same.
            if admitted, let system = machine as? any ScheduledSystem {
                run.held = Set(system.layout.runners.flatMap(\.steps))
            }
            guard let step = try run.take(&machine) else { return }
            try finish(step.taken, on: &machine, committed: &committed, everyStep: everyStep, deliver: deliver)
        }
    }

    /// Counts the step `taken` and, for one taken on a copy, stores the machine after it and delivers its outputs.
    /// The run's machine is the only holder of its state while a step runs in place.
    private static func finish(_ taken: Taken, on machine: inout Machine, committed: inout Int, everyStep: Bool = false,
                               deliver: ([Machine.Output], Machine) throws -> Void) throws {
        committed += 1
        switch taken {
        case .inPlace:
            if everyStep { try deliver([], machine) }
        case .copy(let outcome):
            machine = outcome.machine
            let outputs = try outcome.requests.map(Machine._liveOutput)
            if everyStep || !outputs.isEmpty { try deliver(outputs, machine) }
        }
    }

    /// The input `action` as one step from `machine`. A model takes no input while one of its inside steps can run
    /// (`SystemMachine`'s busy rule), as at its start before any run: when only that holds the input back, the inside
    /// steps the model picks run first, until none can, and the input after them, as the check also allows. An input
    /// the model refuses for any other reason is refused with the machine as it was. When it has no outcome, the error
    /// says why.
    private mutating func inputWhenQuiet(_ action: Machine.Action, to machine: inout Machine, committed: inout Int,
                                         deliver: ([Machine.Output], Machine) throws -> Void) throws -> Taken {
        do {
            return .copy(try input(action, to: machine))
        } catch GeneratedMachineError.noMatchingSuccessor(let reason) {
            guard Machine._isInput(action), try machine._liveInputWaitsForQuiet(action), let first = try take(&machine)?.taken else {
                throw GeneratedMachineError.noMatchingSuccessor(reason: reason)
            }
            var step: Taken? = first
            while let taken = step {
                try Self.finish(taken, on: &machine, committed: &committed, deliver: deliver)
                step = try take(&machine)?.taken
            }
            return .copy(try input(action, to: machine))
        }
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
    /// Ask for one binding at a time in the model's order. A successful turn
    /// spends its budget only once, whether it ran on a value or a wire.
    mutating func next<Result>(count: Int, order: inout [Int],
                               attempt: (Int, Bool) throws -> Result?) throws -> (number: Int, taken: Result)? {
        if order.count != count { order = SystemScheduling.firstOrder(count: count) }
        guard count > 0 else { return nil }
        if phase == .idle { try begin(inDomain: true) }
        let admitted = Self.stepAdmission(steps: committed, limit: stepLimit, cancelled: false) == .admit
        for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false) {
            guard let result = try attempt(position, admitted) else { continue }
            guard admitted else { throw MachineRunError.stillRunning(steps: committed) }
            try commit()
            order = SystemScheduling.afterRunning(position, in: order)
            return (position, result)
        }
        return nil
    }
}

extension LiveMachine {
    /// A model with no busy rule takes or refuses an input as it stands.
    @_documentation(visibility: internal)
    public func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool { false }

    /// A model whose every action is an input.
    @_documentation(visibility: internal)
    public static func _isInput(_: Action) -> Bool { true }

    @_documentation(visibility: internal)
    public static func _notAnInput(_ action: Action) -> any Error {
        GeneratedMachineError.noMatchingSuccessor(reason: "\(action) is a step inside the model, not an input")
    }

    /// A model without `@Linked` members: its own actor takes every inside step.
    @_documentation(visibility: internal)
    public static var _liveLinkedRunners: [Set<Int>] { [] }

    @_documentation(visibility: internal)
    public static func _sentByHolder(_ action: Action) -> Bool { false }

    /// A machine whose every step runs on a copy.
    @_documentation(visibility: internal)
    public mutating func _liveTakeInPlace(_: Int) throws -> Bool? { nil }

    /// A machine that runs every step through its machine.
    @_documentation(visibility: internal)
    public mutating func _liveRunOnModel(_: Action?, admitted _: Bool = false, everyStep _: Bool, guarded _: Bool, committed _: inout Int,
                                         deliver _: ([Output], Self) throws -> Void) throws -> Bool {
        false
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
    public func _liveTurnOutcomes(_ candidates: [Action]) throws
        -> [(machine: Self, requests: [TransitionEffectObservation])] {
        var seen: Set<Identity> = []
        var outcomes: [(machine: Self, requests: [TransitionEffectObservation])] = []
        for action in candidates {
            try visitOutcomes(for: action) { event in
                if case .step(let step) = event, seen.insert(step.successor.snapshot).inserted {
                    outcomes.append((step.successor, step.outputs))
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
