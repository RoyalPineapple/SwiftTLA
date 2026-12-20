// The actor an application runs a model in. The developer writes the model; this file is the same for every model.
//
//     let camera = try await Camera.Machine.Actor(configuration: .init(attemptLimit: 8)) { output, state, inbox in
//         switch output {
//         case .startWriter(let attempt):
//             Task { await writer.start(attempt); try await inbox.send(.writerStarted(attempt: attempt)) }
//         }
//     }
//     try await camera.send(.record)
//
// The guarantee: for the checked model, configuration and starting states, every step the actor commits is a step
// the check took and every state it commits is a state the check visited. What makes that true here:
//
// - State changes only through `send` and the startup run. Both use the one run loop (`MachineRun.run`), the same
//   one a machine's own `send` and a session use.
// - A step never suspends, so actor isolation runs an input and the inside steps after it as one unbroken run.
// - An input outside the model's domains is refused before any step (`MachineActorError.outOfDomain`).
// - A run that stops after a committed step (the step budget, an inside step with several outcomes) stops the actor
//   for good: the actor is then not quiet, and an input there is not a step the check took.

/// A machine the library can run as an actor: a machine an application sends to, which says which inputs it takes
/// now. `@TLAModel` gives the conformance to every model with an input; a model with members (`SystemMachine`) has it
/// from the library.
public protocol ActorMachine: LiveMachine where Action: Sendable {
    /// Whether `action` has a successor now.
    func isEnabled(_ action: Action) throws -> Bool
    /// The inputs with a successor now.
    func enabledActions() throws -> [Action]
}

/// A machine with no configuration: it starts from its declared state, or one of its initial states.
public protocol UnconfiguredActorMachine: ActorMachine, PublicDispatchMachine {
    static func makeMachine() throws -> Self
    static func makeMachine(_ initial: State) throws -> Self
}

/// A machine with a configuration.
public protocol ConfiguredActorMachine: ActorMachine, PublicDispatchMachine, ConfiguredGeneratedModel {
    static func makeMachine(configuration: Configuration) throws -> Self
}

/// Why a `MachineActor` refused an input or stopped.
public enum MachineActorError: Error, Equatable, Sendable {
    /// Why a run stopped after it had committed a step.
    public enum StopReason: Equatable, Sendable {
        /// The run took the step budget of inside steps and could take another (`SystemScheduling.continuesRun`).
        case stillRunning(steps: Int)
        /// An inside step had several outcomes; a running model never chooses.
        case ambiguous
        /// Another error after a committed step, described.
        case failed(String)
    }

    /// The input is not one the model's domains allow, so the check never tried it. Nothing changed.
    case outOfDomain
    /// A run stopped after it had committed a step. Those steps and their outputs stand. The actor takes no more
    /// input: every later `send` throws this again.
    case stopped(StopReason)
}

/// Runs one model as an actor: one input at a time, each followed by the inside steps the model picks until none can
/// run. Outputs go to the handler given when the actor is made, right after the step that made them, with the state
/// after that step.
public actor MachineActor<Machine: ActorMachine> {
    /// Sends inputs back to the actor that called the handler. It is the only thing a handler gets that can reach
    /// the actor, and it can only send inputs.
    public struct Inbox: Sendable {
        fileprivate let actor: MachineActor

        /// Sends `action` to the actor, as `MachineActor.send(_:)` does. A reply sent while the actor is still in a
        /// run (its startup included) waits until the run has ended.
        public func send(_ action: Machine.Action) async throws {
            try await actor.send(action)
        }
    }

    /// The handler: called synchronously on the actor, once per output, in order, right after the step that made it,
    /// with the model's state after that step. It cannot call `send` without `await`, so it never starts a run inside
    /// a run. Slow work goes in a `Task`, and its answer comes back through the inbox as an input.
    public typealias Handler = @Sendable (Machine.Output, Machine.LiveState, Inbox) -> Void

    private var machine: Machine
    private let handler: Handler?
    private var stopReason: MachineActorError.StopReason?
    /// Whether the flight task runs: it takes the steps in flight (those of `@Linked` members and of the wires touching
    /// one) one at a time, and lets other calls in between.
    private var flying = false

    /// Replay takes the recorded startup turns itself. No flight task or external inbox can race it.
    private init(replaying machine: Machine) {
        self.machine = machine
        handler = nil
    }

    package static func replay<Spec>(_ plan: SystemReplay<Spec>) async throws -> Machine where Machine == SystemMachine<Spec> {
        try await Self(replaying: plan.start).runReplay(plan)
    }

    private func runReplay<Spec>(_ plan: SystemReplay<Spec>) throws -> Machine where Machine == SystemMachine<Spec> {
        try plan.run(&machine)
        return machine
    }

    /// Makes the actor and runs the model's inside steps until none can run, so a process is at its first wait when
    /// the actor is returned. The initializer is `async` so that it runs on the actor: a reply sent through the inbox
    /// during startup waits until the whole startup run has ended. If the startup run stops after a committed step,
    /// the outputs already delivered stand, the initializer throws `stopped`, and a waiting reply gets `stopped` too.
    public init(machine: Machine, handler: Handler?) async throws {
        self.machine = machine
        self.handler = handler
        try run(nil)
        startFlight()
    }

    /// The author's model struct now, as a handler gets it: a value. Another caller may send between two reads.
    public var model: Machine.LiveState {
        get throws { try machine._liveState }
    }

    /// Whether `action` would be taken now. Advisory: another caller may send first.
    public func isEnabled(_ action: Machine.Action) throws -> Bool {
        try machine.isEnabled(action)
    }

    /// The inputs that would be taken now. Advisory: another caller may send first.
    public func enabledActions() throws -> [Machine.Action] {
        try machine.enabledActions()
    }

    /// Takes `action` as one step, then the inside steps the model picks until none can run, as one unbroken run.
    ///
    /// Before any step: an input outside the model's domains throws `outOfDomain`, and an input the model does not
    /// take now throws what the machine throws (`GeneratedMachineError.noMatchingSuccessor`, or the model's own
    /// refusal). In both cases nothing changed and no output was made. After a committed step, any error stops the
    /// actor (`stopped`).
    public func send(_ action: Machine.Action) throws {
        let inDomain = stopReason == nil ? try machine.actionCandidates().contains(action) : false
        switch LiveExecution.actorAdmission(stopped: stopReason != nil, inDomain: inDomain) {
        case .admit: try run(action)
        case .stopped:
            guard let stopReason else { preconditionFailure("The actor has no stop reason.") }
            throw MachineActorError.stopped(stopReason)
        case .outOfDomain: throw MachineActorError.outOfDomain
        }
        startFlight()
    }

    /// Waits until nothing is in flight: every message to or from a `@Linked` has been delivered and every peer has
    /// taken the steps it can take. Throws `stopped` when a step in flight stopped the actor.
    public func settle() async throws {
        while flying { await Task.yield() }
        if let stopReason { throw MachineActorError.stopped(stopReason) }
    }

    /// The run of an input (or of the startup): it leaves the steps in flight to the flight task.
    private func run(_ input: Machine.Action?) throws {
        var committed = 0
        do {
            try MachineRun.run(&machine, input: input, committed: &committed,
                               holding: Machine._liveInFlightInsideSteps) { outputs, after in
                try deliver(outputs, after: after)
            }
        } catch {
            guard LiveExecution.stopsAfterFailure(committed: committed) else { throw error }
            throw stop(error)
        }
    }

    private func deliver(_ outputs: [Machine.Output], after: Machine) throws {
        guard let handler else { return }
        let state = try after._liveState
        let inbox = Inbox(actor: self)
        for output in outputs { handler(output, state, inbox) }
    }

    /// Stops the actor after a committed step: the steps taken stand, and every later call throws `stopped`.
    private func stop(_ error: any Error) -> MachineActorError {
        let reason: MachineActorError.StopReason
        switch error {
        case MachineRunError.stillRunning(let steps): reason = .stillRunning(steps: steps)
        case GeneratedMachineError.ambiguousAction: reason = .ambiguous
        default: reason = .failed(String(describing: error))
        }
        stopReason = reason
        return MachineActorError.stopped(reason)
    }

    /// Starts the flight task, unless it runs or the model has nothing that can be in flight.
    private func startFlight() {
        guard !flying, stopReason == nil, !Machine._liveInFlightInsideSteps.isEmpty else { return }
        flying = true
        Task { await self.fly() }
    }

    /// Takes the inside steps the model picks, in flight or not, one at a time, until none can run. Between two steps
    /// other calls run: an input may arrive while a message is still on its way to a peer, as the check allows (it
    /// takes every input at every state). Each step is a checked step; the scheduler takes the enabled steps round
    /// robin, so every message in flight is delivered.
    private func fly() async {
        defer { flying = false }
        var run = MachineRun<Machine>()
        while stopReason == nil {
            do {
                guard let (_, outcome) = try run.next(after: machine) else { return }
                let outputs = try outcome.requests.map(Machine._liveOutput)
                machine = outcome.machine
                if !outputs.isEmpty { try deliver(outputs, after: machine) }
            } catch {
                _ = stop(error)
                return
            }
            await Task.yield()
        }
    }
}

extension MachineActor where Machine.Output == Never {
    /// Makes the actor of a machine with no outputs: it needs no handler.
    public init(machine: Machine) async throws {
        try await self.init(machine: machine, handler: nil)
    }
}

extension MachineActor where Machine: UnconfiguredActorMachine, Machine.Output == Never {
    /// Starts the model from its declared state.
    public init() async throws {
        try await self.init(machine: Machine.makeMachine(), handler: nil)
    }

    /// Starts the model from `initial`, which must be one of its initial states.
    public init(_ initial: Machine.State) async throws {
        try await self.init(machine: Machine.makeMachine(initial), handler: nil)
    }
}

extension MachineActor where Machine: UnconfiguredActorMachine {
    /// Starts the model from its declared state; `handler` receives its outputs.
    public init(_ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(), handler: handler)
    }

    /// Starts the model from `initial`, which must be one of its initial states; `handler` receives its outputs.
    public init(_ initial: Machine.State, _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(initial), handler: handler)
    }
}

extension MachineActor where Machine: ConfiguredActorMachine, Machine.Output == Never {
    /// Starts the model with `configuration` from its declared state.
    public init(configuration: Machine.Configuration) async throws {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: nil)
    }

    /// Starts the model with `configuration` from `initial`, which must be one of its initial states.
    public init(_ initial: Machine.State, configuration: Machine.Configuration) async throws {
        try await self.init(machine: Machine.makeMachine(initial, configuration: configuration), handler: nil)
    }
}

extension MachineActor where Machine: ConfiguredActorMachine {
    /// Starts the model with `configuration` from its declared state; `handler` receives its outputs.
    public init(configuration: Machine.Configuration, _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: handler)
    }

    /// Starts the model with `configuration` from `initial`, which must be one of its initial states.
    public init(_ initial: Machine.State, configuration: Machine.Configuration,
                _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(initial, configuration: configuration), handler: handler)
    }
}

extension MachineActor where Machine: GeneratedModelMachine {
    /// The model's state now: a value. Another caller may send between two reads.
    public var state: Machine.State { machine.state }
}

/// A model with members runs as an actor like any model. Its children run inside the run of each input; its `@Linked`
/// members, and the wires that touch them, run after it, on their own (`settle()` waits for them).
extension SystemMachine: ActorMachine {
    public typealias Actor = MachineActor<Self>

    public func enabledActions() throws -> [Action] {
        var seen: Set<Action> = []
        return try Spec.inputs(at: snapshot.members, configuration: snapshot.configuration).map(\.action).filter { seen.insert($0).inserted }
    }
}

extension MachineActor {
    /// Makes the actor of a model with members and no configuration, with `handler` for its outputs (nil: the model
    /// has none, or the application does not read them).
    public init<Spec: SystemSpecification>(_ handler: Handler? = nil) async throws
        where Machine == SystemMachine<Spec>, Spec.Configuration == EmptyModelConfiguration {
        try await self.init(machine: Machine.makeMachine(), handler: handler)
    }

    /// Makes the actor of a model with members and a configuration.
    public init<Spec: SystemSpecification>(configuration: Spec.Configuration, _ handler: Handler? = nil) async throws
        where Machine == SystemMachine<Spec> {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: handler)
    }
}
