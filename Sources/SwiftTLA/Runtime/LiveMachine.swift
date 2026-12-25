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
    /// Whether `action` is an input, not one of the model's inside steps. An inside step named as an input is refused
    /// without running anything.
    @_documentation(visibility: internal)
    static func _isInput(_ action: Action) -> Bool
    /// The inside steps that each `@Linked` member's actor takes, one set for each linked member at any depth: the
    /// messages arriving at its door and its own inside steps. A `MachineActor` leaves them to those actors; a `send` on
    /// a value takes them in its run.
    @_documentation(visibility: internal)
    static var _liveLinkedRunners: [Set<Int>] { get }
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
    /// The outcomes of the inside step `number`, one list for each member of the process population whose turn it is,
    /// in a fixed order: an empty list for a member that cannot run. Each member's turn is an inside step of its own.
    @_documentation(visibility: internal)
    func _liveMemberOutcomes(_ number: Int) throws -> [[(machine: Self, requests: [TransitionEffectObservation])]]
    /// Takes the inside step `number` in place when the compiler lets it run so: true when it ran, false when it cannot
    /// run here (the machine is unchanged), nil when the step runs on a copy, through `_liveInsideOutcomes`. A step that
    /// runs in place makes no request.
    @_documentation(visibility: internal)
    mutating func _liveTakeInPlace(_ number: Int) throws -> Bool?
    /// Runs the input `action`, if any, and the inside steps after it on the author's struct (`_runHeld`). False, with
    /// nothing changed, when the model does not run that way or the input does not run in place.
    @_documentation(visibility: internal)
    mutating func _liveRunHeld(_ action: Action?, everyStep: Bool, committed: inout Int,
                               deliver: ([Output], Self) throws -> Void) throws -> Bool
    /// Runs the input `action` and the inside steps after it on the author's struct, when the model runs so
    /// (`DirectRun`), handing each step's outputs to `deliver` with the machine after it.
    @_documentation(visibility: internal)
    mutating func _liveRunDirectly(_ action: Action, guarded: Bool, committed: inout Int,
                                   deliver: ([Output], Self) throws -> Void) throws -> _LiveDirectOutcome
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
    fileprivate(set) var order: [Int]
    /// The inside steps the run has taken.
    fileprivate(set) var taken = 0
    /// The inside steps this run leaves alone: in a `MachineActor`, those another actor takes.
    var held: Set<Int>
    /// For each inside step, how many members its population has, once asked, when that cannot change in a run.
    private var populationCounts: [Int]?
    /// Where the run's random picks come from. Nil: a step with several outcomes throws
    /// `GeneratedMachineError.ambiguousAction`, as the checker runs its own engine models, so a check gives the same
    /// report every time.
    let picker: ChoicePicker?
    /// The requests the model's processes send to services, and the replies. A service call's step waits until its
    /// reply is here; a machine with no gateway never gets one.
    let services: ServiceCalls
    /// Whether the run stops at the step guard (`SystemScheduling.continuesRun`): every run of an application's model
    /// does. The library's own runs of its engine models do not.
    let guarded: Bool
    /// Steps taken in place since the last checkpoint, the next checkpoint, and the state at the last one. A step taken
    /// in place cannot tell whether it changed anything without a copy, so the run compares states at checkpoints
    /// spaced ever further apart; when two match, it asks each turn on a copy from then on (`moves`), so a turn that is
    /// no step is not taken for ever.
    private var inPlace = (count: 0, checkpoint: 1, mark: nil as Machine.Snapshot?)
    private var askEachTurn = false
    /// Steps taken without asking whether they were steps: in place, or on the author's struct before a hand-over.
    /// Some of them may have been turns that are no step, so they do not count against the guard once it is reached:
    /// the run then asks each turn and counts again.
    var unasked = 0
    /// Steps taken before the guard was reached and no longer counted: added back when the run is stopped.
    var recounted = 0

    init(holding held: Set<Int> = [], picking picker: ChoicePicker? = nil, services: ServiceCalls = ServiceCalls(),
         guarded: Bool = true) {
        order = SystemScheduling.firstOrder(count: Machine._liveInsideStepCount)
        self.held = held
        self.picker = picker
        self.services = services
        self.guarded = guarded
    }

    /// The outcomes of the inside step `number`, one list for each member, without the turns that are no step
    /// (`SystemScheduling.isMove`): a turn that waits with `.pending` changes nothing and says nothing. A turn that
    /// read a service's answer has heard from outside, and taking it uses the answer up, so it is a step.
    static func moves(of machine: Machine, step number: Int) throws -> [[Outcome]] {
        let before = machine.snapshot
        let members = try machine._liveMemberOutcomes(number)
        let heard = ServiceCalls.current?.readAnswer(number) ?? false
        return members.map { outcomes in
            outcomes.filter {
                SystemScheduling.isMove(changed: $0.machine.snapshot != before, said: heard || !$0.requests.isEmpty)
            }
        }
    }

    /// How many inside steps `machine` has now: a system with copies numbers its steps in each state.
    static func insideStepCount(of machine: Machine) -> Int {
        (machine as? any ScheduledSystem)?.layout.count ?? Machine._liveInsideStepCount
    }

    /// The input `action` as one step from `machine`. When it has no outcome, the error says why.
    func input(_ action: Machine.Action, to machine: Machine) throws -> Outcome {
        let (outcomes, reason) = try RefusalReasons.collecting {
            try ChoicePicker.$current.withValue(picker) { try machine._liveInputOutcomes(action) }
        }
        return try pick(outcomes, missing: .noMatchingSuccessor(reason: reason))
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
        // A service call's step reads its reply from the run's service calls, and asks for one when none is here.
        try ServiceCalls.$current.withValue(services) { try takeAnswering(&machine) }
    }

    private mutating func takeAnswering(_ machine: inout Machine) throws -> (number: Int, taken: Taken)? {
        var (populations, asked) = try populations(of: machine)
        if order.count != populations.reduce(0, +) { order = SystemScheduling.firstOrder(count: populations.reduce(0, +)) }
        // Each position of `order` is one member of one inside step's population, in the order of
        // `_liveMemberOutcomes`. Every wire is weakly fair: the running model takes the steps round robin.
        for position in SystemScheduling.tryingOrder(order: order, oldestFirst: false) {
            var (number, member) = (0, position - 1)
            while member >= populations[number] {
                member -= populations[number]
                number += 1
            }
            guard !held.contains(number + 1) else { continue }
            if populations[number] == 1, !askEachTurn, SystemScheduling.continuesRun(taken: taken, guarded: guarded) {
                services.reading(number + 1)
                let read = services.answersRead
                // A turn that read a service's answer is a step even when it changes nothing (`moves`).
                switch try machine._liveTakeInPlace(number + 1).map({ $0 || services.answersRead > read }) {
                case true?:
                    services.taken(number + 1)
                    order = SystemScheduling.afterRunning(position, in: order)
                    taken += 1
                    unasked += 1
                    inPlace.count += 1
                    if inPlace.count == inPlace.checkpoint {
                        if machine.snapshot == inPlace.mark { askEachTurn = true }
                        inPlace = (count: 0, checkpoint: inPlace.checkpoint * 2, mark: machine.snapshot)
                    }
                    return (number: position, taken: .inPlace)
                case false?:
                    continue
                case nil:
                    break
                }
            }
            services.reading(number + 1)
            // Every outcome is asked for, with no random pick, so the pick is made among the turns that are steps:
            // a pick that is no step would end the run where another pick goes on.
            if asked[number] == nil {
                asked[number] = try ChoicePicker.$current.withValue(nil) { try Self.moves(of: machine, step: number + 1) }
            }
            // `moves` keeps only the turns that are steps: the check sees no move in the others either.
            let outcomes = asked[number]?[member] ?? []
            guard !outcomes.isEmpty else { continue }
            if !SystemScheduling.continuesRun(taken: taken, guarded: guarded) {
                // The guard counts steps. Those taken unasked may include turns that are no step: from here each
                // turn is asked, and only the steps asked count, so a run whose steps stop within the guard is not
                // stopped by its waiting turns.
                guard unasked > 0 else { throw MachineRunError.stillRunning(steps: taken + recounted) }
                (askEachTurn, taken, unasked, recounted) = (true, taken - unasked, 0, recounted + unasked)
            }
            let outcome = try pick(outcomes, missing: .noMatchingSuccessor(reason: RefusalReasons.unexplained))
            services.taken(number + 1)
            order = SystemScheduling.afterRunning(position, in: order)
            taken += 1
            return (number: position, taken: .copy(outcome))
        }
        return nil
    }

    /// For each inside step, how many members its population has (one for a step that is not a process population),
    /// and the outcomes asked to count them. The members of a population are those of the machine's configuration,
    /// so once counted they stand for the run, unless the machine is a system whose copies change its steps.
    private mutating func populations(of machine: Machine) throws -> ([Int], [Int: [[Outcome]]]) {
        if let known = populationCounts { return (known, [:]) }
        let system = machine as? any ScheduledSystem
        let fixed = system.map { type(of: $0).hasFixedShape } ?? true
        let count = Self.insideStepCount(of: machine)
        var asked: [Int: [[Outcome]]] = [:]
        for number in 0..<count {
            services.reading(number + 1)
            asked[number] = try ChoicePicker.$current.withValue(nil) { try Self.moves(of: machine, step: number + 1) }
        }
        let counts = (0..<count).map { asked[$0]?.count ?? 0 }
        if fixed { populationCounts = counts }
        return (counts, asked)
    }

    /// The one run loop every way of running a model shares: the machine's `send`, a session's `send` and
    /// `MachineActor`. It takes `input` as one step (no input: a startup run of inside steps only), then the inside
    /// steps the model picks until none can run. After each step that made outputs it calls `deliver` with them, in
    /// order, and the machine after that step. `committed` counts the steps taken, so a caller can tell an error
    /// before any step (nothing changed) from one after (the steps taken stand). After an error `machine` holds the
    /// state after its last step.
    static func run(_ machine: inout Machine, input: Machine.Action?, committed: inout Int, holding held: Set<Int> = [],
                    picking picker: ChoicePicker? = nil, guarded: Bool = true,
                    deliver: ([Machine.Output], Machine) throws -> Void) throws {
        var run = MachineRun<Machine>(holding: held, picking: picker, guarded: guarded)
        var step: Taken?
        // A model whose members are all `@Owned` runs on its own struct (`DirectRun`), and hands the run back when a
        // step it cannot take in place could be next.
        // A model that runs on its own struct (`_runHeld`) takes the whole run there.
        // A run without a picker, as the checker runs its engine models, must see an ambiguous step, so it goes the
        // other way.
        if held.isEmpty, picker != nil,
           try ChoicePicker.$current.withValue(picker, operation: {
               try machine._liveRunHeld(input, everyStep: false, committed: &committed, deliver: deliver)
           }) { return }
        var direct: DirectRunOutcome?
        if let input, held.isEmpty {
            direct = try machine._liveRunDirectly(input, guarded: guarded, committed: &committed, deliver: deliver).outcome
        }
        switch (input, direct) {
        case (_, .finished?):
            return
        case (_, .handOver(let order, let taken)?):
            run.order = order
            run.taken = taken
            run.unasked = taken
            step = try run.take(&machine)?.taken
        case (let input?, _):
            step = try run.inputWhenQuiet(input, to: &machine, committed: &committed, deliver: deliver)
        case (nil, _):
            step = try run.take(&machine)?.taken
        }
        while let taken = step {
            step = nil
            try finish(taken, on: &machine, committed: &committed, deliver: deliver)
            step = try run.take(&machine)?.taken
        }
    }

    /// Counts the step `taken` and, for one taken on a copy, stores the machine after it and delivers its outputs.
    /// The run's machine is the only holder of its state while a step runs in place.
    private static func finish(_ taken: Taken, on machine: inout Machine, committed: inout Int,
                               deliver: ([Machine.Output], Machine) throws -> Void) throws {
        committed += 1
        guard case .copy(let outcome) = taken else { return }
        let outputs = try outcome.requests.map(Machine._liveOutput)
        machine = outcome.machine
        if !outputs.isEmpty { try deliver(outputs, machine) }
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
    /// A model with no busy rule takes or refuses an input as it stands.
    @_documentation(visibility: internal)
    public func _liveInputWaitsForQuiet(_ action: Action) throws -> Bool { false }

    /// A model whose every action is an input.
    @_documentation(visibility: internal)
    public static func _isInput(_: Action) -> Bool { true }

    /// A model without `@Linked` members: its own actor takes every inside step.
    @_documentation(visibility: internal)
    public static var _liveLinkedRunners: [Set<Int>] { [] }

    /// A machine whose every step runs on a copy.
    @_documentation(visibility: internal)
    public mutating func _liveTakeInPlace(_: Int) throws -> Bool? { nil }

    /// A machine that runs every step through its machine.
    @_documentation(visibility: internal)
    public mutating func _liveRunHeld(_: Action?, everyStep _: Bool, committed _: inout Int,
                                      deliver _: ([Output], Self) throws -> Void) throws -> Bool {
        false
    }

    /// A machine that runs every step on the system machine or its own.
    @_documentation(visibility: internal)
    public mutating func _liveRunDirectly(_: Action, guarded _: Bool, committed _: inout Int,
                                          deliver _: ([Output], Self) throws -> Void) throws -> _LiveDirectOutcome {
        _LiveDirectOutcome(.declined)
    }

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
    /// `GeneratedMachineError.ambiguousAction`, and the run has no step guard: the checker runs its own engine models
    /// this way. Each engine model's check proves that its runs end, and a run's length grows with the graph it is
    /// given, so no fixed guard fits it.
    @discardableResult
    package mutating func sendTakingOnlyOutcome(_ action: Action) throws -> [Output] {
        try send(action, picking: nil, guarded: false)
    }

    private mutating func send(_ action: Action, picking picker: ChoicePicker?, guarded: Bool = true) throws -> [Output] {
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

/// How far a run on the author's struct got (`LiveMachine._liveRunDirectly`).
@_documentation(visibility: internal)
public struct _LiveDirectOutcome {
    let outcome: DirectRunOutcome

    init(_ outcome: DirectRunOutcome) { self.outcome = outcome }
}
