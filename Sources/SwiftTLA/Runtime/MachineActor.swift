// The actor an application runs a model in. The developer writes the model; this file is the same for every model.
//
//     let camera = try await Camera.Actor(configuration: .init(attemptLimit: 8)) { output, state, inbox in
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
// - A step with several outcomes takes one the check tried: the run picks among the step's outcomes, each equally
//   likely, with the generator given when the actor is made.
// - A run that stops after a committed step (the step budget) stops the actor for good: the actor is then not quiet,
//   and an input there is not a step the check took.

/// A machine the library can run as an actor: a machine an application sends to, which says which inputs it takes
/// now. `@TLAModel` gives the conformance to every model with an input; a model with members (`SystemMachine`) has it
/// from the library.
public protocol ActorMachine: LiveMachine where Action: Sendable, Output: Sendable {
    /// What the app passes to start the actor so the model's service calls get replies: `any Model.Services`, where a
    /// model's `Services` covers its own `@Service` properties and those of its `@Owned` members. For a model that needs
    /// none it is `any Sendable` (`NoServices`): Swift offers the initializers without `services:` only then, so a model
    /// with services, its own or a member's, can't start without a gateway.
    associatedtype Gateway: Sendable = NoServices
    /// Whether `action` has a successor now.
    func isEnabled(_ action: Action) throws -> Bool
    /// The inputs with a successor now.
    func enabledActions() throws -> [Action]
    @_documentation(visibility: internal)
    func _acceptsArguments(_ action: Action) throws -> Bool
}

extension ActorMachine {
    public func _acceptsArguments(_ action: Action) throws -> Bool {
        try actionCandidates().contains(action)
    }
}

/// The gateway of a model that makes no service calls, itself or through a member: there is none to pass.
public typealias NoServices = any Sendable

/// A machine with no configuration: it starts from its declared state, or one of its initial states.
public protocol UnconfiguredActorMachine: ActorMachine, PublicDispatchMachine {
    static func makeMachine() throws -> Self
    static func makeMachine(_ initial: Self) throws -> Self
}

/// A machine with a configuration.
public protocol ConfiguredActorMachine: ActorMachine, PublicDispatchMachine, ConfiguredGeneratedModel {
    static func makeMachine(configuration: Configuration) throws -> Self
}

/// Why a `MachineActor` refused an input or stopped.
public enum MachineActorError: Error, Equatable, Sendable {
    /// Why a run stopped after it had committed a step.
    public enum StopReason: Equatable, Sendable {
        /// The run took the step budget of inside steps and could take another (`LiveExecution.stepAdmission`).
        case stillRunning(steps: Int)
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
///
/// Linked messages stay in the model's queues across the input boundary. One scheduled run on this actor
/// takes the inside steps of the whole composition. Sending an input, resuming a service and parking the run
/// are serialized with each other, so the state and random choices have a single writer.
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
    private let picker: ChoicePicker
    private var schedule = _TurnOrder()
    private let services: ServiceCalls?
    private let observer: (@Sendable (CommittedStep<Machine>) -> Void)?
    private var stopReason: MachineActorError.StopReason?
    private var pending: Task<Void, Never>?
    private let handler: Handler?
    /// Makes the actor and runs the model's inside steps until none can run, so a process is at its first wait when
    /// the actor is returned. The initializer is `async` so that it runs on the actor: a reply sent through the inbox
    /// during startup waits until the whole startup run has ended. If the startup run stops after a committed step,
    /// the outputs already delivered stand, the initializer throws `stopped`, and a waiting reply gets `stopped` too.
    ///
    /// A step with several outcomes takes one at random, each equally likely, drawn from `generator`. A test that
    /// must repeat a run passes a seeded one.
    public init(machine: Machine, using generator: some RandomNumberGenerator = SystemRandomNumberGenerator(),
                handler: Handler?) async throws where Machine.Gateway == NoServices {
        try await self.init(machine: machine, gateway: nil, using: generator, handler: handler)
    }

    /// Calls `observer` on this actor for every committed step, including deferred deliveries, in commit order.
    /// A checker reads the run through it to confirm that each step is one the check took.
    @_spi(Checking)
    public init(machine: Machine, using generator: some RandomNumberGenerator = SystemRandomNumberGenerator(),
                observing observer: @escaping @Sendable (CommittedStep<Machine>) -> Void,
                handler: Handler?) async throws where Machine.Gateway == NoServices {
        try await self.init(machine: machine, gateway: nil, using: generator, observer: observer, handler: handler)
    }

    init(machine: Machine, gateway: (any Sendable)?,
         using generator: some RandomNumberGenerator = SystemRandomNumberGenerator(),
         observer: (@Sendable (CommittedStep<Machine>) -> Void)? = nil, handler: Handler?) async throws {
        var generator = generator
        self.machine = machine
        picker = ChoicePicker(using: &generator)
        services = gateway.map { ServiceCalls(gateway: $0) }
        self.observer = observer
        self.handler = handler
        try run(nil)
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

    /// Takes `action` and the holder's inside steps as one run. Linked deliveries are separate turns.
    ///
    /// Before any step: an input outside the model's domains throws `outOfDomain`, and an input the model does not
    /// take now throws what the machine throws (`GeneratedMachineError.noMatchingSuccessor`, or the model's own
    /// refusal). In both cases nothing changed and no output was made. After a committed step, any error stops the
    /// actor (`stopped`).
    public func send(_ action: Machine.Action) throws {
        let inDomain = stopReason == nil ? try machine._acceptsArguments(action) : false
        switch LiveExecution.actorAdmission(stopped: stopReason != nil, inDomain: inDomain) {
        case .admit: try run(action)
        case .stopped:
            guard let stopReason else { preconditionFailure("The actor has no stop reason.") }
            throw MachineActorError.stopped(stopReason)
        case .outOfDomain: throw MachineActorError.outOfDomain
        }
    }

    /// Waits for queued deliveries and all the work they enable. External services can still be in flight.
    public func settle() async throws {
        while let pending { await pending.value }
        if let stopReason { throw MachineActorError.stopped(stopReason) }
    }

    /// The task is both the wake reservation and the completion that settle waits for. The final quiet
    /// check and release of the reservation cannot be separated by a send or service answer on this actor.
    private func wake(work: Bool) {
        switch Scheduler.wake(reserved: pending != nil, work: work) {
        case .keep: return
        case .park: pending = nil
        case .launch:
            pending = Task {
                defer { wake(work: false) }
                guard stopReason == nil else { return }
                do { try run(nil, draining: true) } catch { _ = stop(error) }
            }
        }
    }

    /// Input runs leave linked sites in flight. The deferred run gives the same scheduler all sites,
    /// including any parent handler made ready by a delivery. A turn is never replayed to publish it.
    private func run(_ input: Machine.Action?, draining: Bool = false) throws {
        var committed = 0
        var before = observer == nil ? nil : machine.snapshot
        var cause = input
        do {
            try MachineRun.run(&machine, input: input, committed: &committed, schedule: &schedule, services: services, picking: picker,
                               admitted: !draining, everyStep: observer != nil) { outputs, after in
                if let observer, let from = before {
                    let to = after.snapshot
                    observer(CommittedStep(input: cause, before: from, after: to))
                    cause = nil
                    before = to
                }
                try deliver(outputs, after: after)
            }
            if !draining {
                let work = pending != nil || (machine as? any ScheduledSystem)?.layout.runners.isEmpty == false
                wake(work: work)
            }
        } catch {
            guard LiveExecution.stopsAfterFailure(committed: committed) else { throw error }
            throw stop(error)
        }

        // The run must settle before a committed request can leave the actor. A later turn
        // can stop the actor before dispatch or while the gateway is suspended.
        guard let services, let gateway = services.gateway else { return }
        for question in services.takeQuestions() {
            Task {
                guard acceptingServices else { return }
                let answer = await question.ask(gateway)
                guard acceptingServices, services.give(answer, for: question) else { return }
                do {
                    try run(nil)
                } catch let error as ServiceReplyOutsideDomain {
                    // A reply outside the checked domain stops even a run that made no progress.
                    _ = stop(error)
                } catch {} // run already stopped the actor if it had committed a step.
            }
        }
    }

    private func stop(_ error: any Error) -> MachineActorError {
        if let stopReason { return .stopped(stopReason) }
        let reason: MachineActorError.StopReason
        switch error {
        case MachineRunError.stillRunning(let steps): reason = .stillRunning(steps: steps)
        default: reason = .failed(String(describing: error))
        }
        stopReason = reason
        return .stopped(reason)
    }

    private var acceptingServices: Bool {
        LiveExecution.actorAdmission(stopped: stopReason != nil, inDomain: true) == .admit
    }

    private func deliver(_ outputs: [Machine.Output], after: Machine) throws {
        guard let handler, !outputs.isEmpty else { return }
        let state = try after._liveState
        let inbox = Inbox(actor: self)
        for output in outputs { handler(output, state, inbox) }
    }
}

/// One committed step, published on the owning actor in execution order.
@_spi(Checking)
public struct CommittedStep<Machine: StateMachine>: Sendable {
    /// The input the step took; nil for an inside step.
    public let input: Machine.Action?
    public let before: Machine.Identity
    public let after: Machine.Identity
}

extension MachineActor where Machine.Output == Never, Machine.Gateway == NoServices {
    /// Makes the actor of a machine with no outputs: it needs no handler.
    public init(machine: Machine) async throws {
        try await self.init(machine: machine, handler: nil)
    }
}

extension MachineActor where Machine: UnconfiguredActorMachine, Machine.Output == Never, Machine.Gateway == NoServices {
    /// Starts the model from its declared state.
    public init() async throws {
        try await self.init(machine: Machine.makeMachine(), handler: nil)
    }

    /// Starts the model from `initial`, which must be one of its initial states.
    public init(_ initial: Machine) async throws {
        try await self.init(machine: Machine.makeMachine(initial), handler: nil)
    }
}

extension MachineActor where Machine: UnconfiguredActorMachine, Machine.Gateway == NoServices {
    /// Starts the model from its declared state; `handler` receives its outputs.
    public init(_ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(), handler: handler)
    }

    /// Starts the model from `initial`, which must be one of its initial states; `handler` receives its outputs.
    public init(_ initial: Machine, _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(initial), handler: handler)
    }
}

extension MachineActor where Machine: ConfiguredActorMachine, Machine.Output == Never, Machine.Gateway == NoServices {
    /// Starts the model with `configuration` from its declared state.
    public init(configuration: Machine.Configuration) async throws {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: nil)
    }

    /// Starts the model with `configuration` from `initial`, which must be one of its initial states.
    public init(_ initial: Machine, configuration: Machine.Configuration) async throws {
        try await self.init(machine: Machine.makeMachine(initial, configuration: configuration), handler: nil)
    }
}

extension MachineActor where Machine: ConfiguredActorMachine, Machine.Gateway == NoServices {
    /// Starts the model with `configuration` from its declared state; `handler` receives its outputs.
    public init(configuration: Machine.Configuration, _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: handler)
    }

    /// Starts the model with `configuration` from `initial`, which must be one of its initial states.
    public init(_ initial: Machine, configuration: Machine.Configuration,
                _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(initial, configuration: configuration), handler: handler)
    }
}

extension MachineActor where Machine: GeneratedModelMachine {
    /// The model's state now: a value. Another caller may send between two reads.
    public var state: Machine { machine }
}

/// The actor runs owned handlers synchronously and schedules linked deliveries as later turns.
extension SystemMachine: ActorMachine {
    public typealias Actor = MachineActor<Self>
    public typealias Gateway = Spec.Gateway

    public func _acceptsArguments(_ action: Action) throws -> Bool {
        try withSentIDs(action) { try inputCandidates().contains(action) }
    }

    func withSentIDs<Result>(_ action: Action, _ body: () throws -> Result) throws -> Result {
        try Self.withSuppliedIDs(action, bounded: !snapshot.configuration.pools.sizes.isEmpty, body)
    }

    public func enabledActions() throws -> [Action] {
        var seen: Set<Action> = []
        var enabled: [Action] = []
        func collect(_ event: MachineOutcome<Self>) -> Bool {
            if case .step(let step) = event, seen.insert(step.action).inserted { enabled.append(step.action) }
            return true
        }
        do {
            if let root = snapshot.owned {
                try visitOwned(root, selected: nil, inputsOnly: true, collect)
            } else {
                try visitNetwork(for: nil, scope: .inputs, collect)
            }
        } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
        return enabled
    }
}

extension SystemMemberMachine {
    static func withSuppliedIDs<Result>(_ action: Action, bounded: Bool, _ body: () throws -> Result) rethrows -> Result {
        guard !Self._systemCopyRoles.isEmpty, !bounded,
              let call = try? Self._systemFormalCall(for: action) else { return try body() }
        var pools = MemberIDPools()
        pools.sent = call.arguments
        return try MemberIDPools.$current.withValue(pools, operation: body)
    }
}

extension MachineActor {
    /// Makes the actor of a model with members and no configuration, with `handler` for its outputs (nil: the model
    /// has none, or the application does not read them).
    public init<Spec: SystemSpecification>(_ handler: Handler? = nil) async throws
        where Machine == SystemMachine<Spec>, Spec.Configuration == EmptyModelConfiguration, Spec.Gateway == NoServices {
        try await self.init(machine: Machine.makeMachine(), handler: handler)
    }

    /// Makes the actor of a model with members and a configuration.
    public init<Spec: SystemSpecification>(configuration: Spec.Configuration, _ handler: Handler? = nil) async throws
        where Machine == SystemMachine<Spec>, Spec.Gateway == NoServices {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: handler)
    }

    /// Makes the actor of a model with members whose own part or members ask services. `services` is the app's one
    /// gateway: every member's requests go to it.
    public init<Spec: SystemSpecification>(services: Spec.Gateway, _ handler: Handler? = nil) async throws
        where Machine == SystemMachine<Spec>, Spec.Configuration == EmptyModelConfiguration {
        try await self.init(machine: Machine.makeMachine(), gateway: services, handler: handler)
    }

    /// Makes the actor of a model with members and a configuration, with the app's one gateway.
    public init<Spec: SystemSpecification>(configuration: Spec.Configuration, services: Spec.Gateway,
                                           _ handler: Handler? = nil) async throws where Machine == SystemMachine<Spec> {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), gateway: services, handler: handler)
    }
}

extension MachineActor where Machine: ServiceMachine {
    /// Makes the actor of a model that makes service calls. `services` is the app's gateway: one value that conforms to
    /// `Model.Services`, so Swift refuses a gateway that leaves out a call. Each service call a process makes goes
    /// to it, and the step takes its answer. A check never uses it: it tries every answer the call's type allows.
    public init(machine: Machine, services: Machine.Gateway, handler: Handler?) async throws {
        try await self.init(machine: machine, gateway: services, handler: handler)
    }
}

extension MachineActor where Machine: ServiceMachine & UnconfiguredActorMachine {
    /// Starts the model from its declared state, with the app's gateway to its services.
    public init(services: Machine.Gateway, _ handler: Handler? = nil) async throws {
        try await self.init(machine: Machine.makeMachine(), gateway: services, handler: handler)
    }
}

extension MachineActor where Machine: ServiceMachine & ConfiguredActorMachine {
    /// Starts the model with `configuration`, with the app's gateway to its services.
    public init(configuration: Machine.Configuration, services: Machine.Gateway, _ handler: Handler? = nil) async throws {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), gateway: services, handler: handler)
    }
}
