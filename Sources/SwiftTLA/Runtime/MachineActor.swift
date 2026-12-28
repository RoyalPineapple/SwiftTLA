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
/// Each `@Linked` member runs on an actor of its own (`LinkedMemberActor`), which takes the messages that arrive at its
/// door and its own inside steps. This actor takes the rest: its inputs, its owned members' steps, and its linked
/// members' outputs, which come back as later steps of its own. All of them share one machine, `SharedMachine`, and
/// take each step under its one lock: the step reads the machine as it is, and publishes the machine after it before
/// the lock opens. So the steps they take, in the order they publish them, are a path the check took.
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

    private let shared: SharedMachine<Machine>
    private let handler: Handler?
    /// The app's gateway: it replies to the model's service calls. Nil for a model with none.
    private let gateway: (any Sendable)?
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

    /// Makes the actor as `init(machine:using:handler:)` does, and calls `observer` with every step the actor or a
    /// `@Linked` member's actor commits, in the order they publish them, under the machine's lock. A checker reads a
    /// run through it to confirm that each step is one the check took. It is the checker's door, not an app API.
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
        let shared = SharedMachine(machine, picker: ChoicePicker(using: &generator), gateway: gateway, observer: observer)
        self.shared = shared
        self.handler = handler
        self.gateway = gateway
        shared.join(self)
        try run(nil)
        // A `@Linked` member's own steps, such as the turns of its process, are its actor's to take from the start.
        shared.wakeMembers()
    }

    /// The author's model struct now, as a handler gets it: a value. Another caller may send between two reads.
    public var model: Machine.LiveState {
        get throws { try shared.machine._liveState }
    }

    /// Whether `action` would be taken now. Advisory: another caller may send first.
    public func isEnabled(_ action: Machine.Action) throws -> Bool {
        try shared.machine.isEnabled(action)
    }

    /// The inputs that would be taken now. Advisory: another caller may send first.
    public func enabledActions() throws -> [Machine.Action] {
        try shared.machine.enabledActions()
    }

    /// Takes `action` as one step, then the inside steps the model picks until none can run, as one unbroken run of
    /// this actor. A `@Linked` member's actor may take its own steps in between: the check takes every order of them.
    ///
    /// Before any step: an input outside the model's domains throws `outOfDomain`, and an input the model does not
    /// take now throws what the machine throws (`GeneratedMachineError.noMatchingSuccessor`, or the model's own
    /// refusal). In both cases nothing changed and no output was made. After a committed step, any error stops the
    /// actor (`stopped`).
    public func send(_ action: Machine.Action) throws {
        let stopReason = shared.stopReason
        let inDomain = stopReason == nil ? try shared.machine._acceptsArguments(action) : false
        switch LiveExecution.actorAdmission(stopped: stopReason != nil, inDomain: inDomain) {
        case .admit: try run(action)
        case .stopped:
            guard let stopReason else { preconditionFailure("The actor has no stop reason.") }
            throw MachineActorError.stopped(stopReason)
        case .outOfDomain: throw MachineActorError.outOfDomain
        }
    }

    /// Waits until nothing is in flight: every message to or from a `@Linked` member has been delivered and every
    /// member has taken the steps it can take. Throws `stopped` when a step stopped the actor.
    public func settle() async throws {
        while shared.isDraining { await Task.yield() }
        if let stopReason = shared.stopReason { throw MachineActorError.stopped(stopReason) }
    }

    /// The run of an input (or of the startup): the input, then this actor's inside steps until none can run.
    private func run(_ input: Machine.Action?) throws {
        var committed = 0
        defer { askServices() }
        // A model without `@Linked` members takes the whole run on its own struct, under the lock (`_runOnModel`).
        if let held = shared.runHeld(input, by: self) {
            committed = held.committed
            do {
                for step in held.steps { try deliver(step.outputs, after: step.after) }
                if let failure = held.failure { throw failure }
            } catch {
                guard LiveExecution.stopsAfterFailure(committed: committed) else { throw error }
                throw shared.stop(error)
            }
            return
        }
        var run = MachineRun<Machine>(picking: shared.picker, services: shared.services)
        do {
            while let (outputs, after) = try shared.step(&run, input: committed == 0 ? input : nil, by: self) {
                committed += 1
                try deliver(outputs, after: after)
            }
        } catch {
            guard LiveExecution.stopsAfterFailure(committed: committed) else { throw error }
            throw shared.stop(error)
        }
    }

    /// Asks the gateway each question the model's processes now wait on. Each answer comes back as a run of its own.
    private func askServices() {
        guard let gateway else { return }
        for question in shared.services.takeQuestions() {
            Task {
                let answer = await question.ask(gateway)
                self.answered(answer, at: question.site)
            }
        }
    }

    private func answered(_ answer: any Sendable, at site: String) {
        guard shared.stopReason == nil else { return }
        shared.services.give(answer, at: site)
        // A step after the first that fails stops the actor; `run` records it. A reply the check never tried stops it
        // even before any step is taken: the step that reads it can never be taken.
        do {
            try run(nil)
        } catch let error as ServiceReplyOutsideDomain {
            _ = shared.stop(error)
        } catch {}
    }

    private func deliver(_ outputs: [Machine.Output], after: Machine) throws {
        guard let handler, !outputs.isEmpty else { return }
        let state = try after._liveState
        let inbox = Inbox(actor: self)
        for output in outputs { handler(output, state, inbox) }
    }
}

extension MachineActor: SharedMachineDrainer {
    /// Takes this actor's inside steps until none can run: a member's actor asked, after it published a step that
    /// may have given this actor one, such as a linked member's output that waits for the model's `@Outputs` method.
    /// Like a `send`, it is one unbroken run of this actor: an input waits until it ends, so the model takes inputs only
    /// when quiet, as the check does. A spare call finds nothing to take.
    func drain() async {
        defer {
            shared.drained()
            askServices()
        }
        var run = MachineRun<Machine>(picking: shared.picker, services: shared.services)
        do {
            while let (outputs, after) = try shared.step(&run, input: nil, by: self) {
                try deliver(outputs, after: after)
            }
        } catch {
            _ = shared.stop(error)
        }
    }
}

/// The actor of one `@Linked` member: it takes the messages that arrive at the member's door and the member's own
/// inside steps, one at a time, under the lock of the machine it shares with the model's actor. It is woken with a
/// plain call, `Task { await member.drain() }`, by whoever published a step: the messages live only in the machine's
/// queues, so a spare `drain()` finds nothing to take.
actor LinkedMemberActor<Machine: ActorMachine>: SharedMachineDrainer {
    private weak var shared: SharedMachine<Machine>?

    init(_ shared: SharedMachine<Machine>) {
        self.shared = shared
    }

    func drain() async {
        guard let shared else { return }
        defer { shared.drained() }
        var run = MachineRun<Machine>(picking: shared.picker, services: shared.services)
        do {
            while let (outputs, _) = try shared.step(&run, input: nil, by: self) {
                // A member's step sends its outputs to the member's outbox; only the model's own steps make outputs
                // that leave the model (`Spec.route`).
                precondition(outputs.isEmpty, "A @Linked member's step made an output that leaves the model.")
                await Task.yield()
            }
        } catch {
            _ = shared.stop(error)
        }
    }
}

/// One step a `MachineActor` or one of its `@Linked` members' actors committed: the machine's complete state before
/// and after it, and the input when the step took one. The steps of one machine come in the order they were
/// published, so in that order they are one path from the machine the actor was made with.
@_spi(Checking)
public struct CommittedStep<Machine: StateMachine>: Sendable {
    /// The input the step took; nil for an inside step.
    public let input: Machine.Action?
    public let before: Machine.Snapshot
    public let after: Machine.Snapshot
}

/// An actor that takes its share of a `SharedMachine`'s steps when asked.
protocol SharedMachineDrainer: Actor {
    /// Takes the actor's steps until none can run, then tells the machine with `drained()`.
    func drain() async
}

/// The machine that a model's actor and the actors of its `@Linked` members share, under one lock. Each step is taken
/// under it: read the machine, take the step, publish the machine after it. A message between two of them lives only
/// in the machine's queues.
final class SharedMachine<Machine: ActorMachine>: Sendable {
    private struct State: Sendable {
        var machine: Machine
        var stopReason: MachineActorError.StopReason?
        weak var parent: (any SharedMachineDrainer)?
        var members: [[Int]: LinkedMemberActor<Machine>] = [:]

        /// Reuse an actor by its path of member indices and copy ids, never by its current step numbers.
        mutating func updateActors(_ shared: SharedMachine<Machine>) {
            guard let layout = (machine as? any ScheduledSystem)?.layout else { return }
            members = Dictionary(uniqueKeysWithValues: layout.runners.map {
                ($0.key, members[$0.key] ?? LinkedMemberActor(shared))
            })
        }

        func held(by taker: ObjectIdentifier) -> Set<Int>? {
            guard let layout = (machine as? any ScheduledSystem)?.layout else { return [] }
            if let parent, ObjectIdentifier(parent) == taker { return Set(layout.runners.flatMap(\.steps)) }
            guard let runner = layout.runners.first(where: { members[$0.key].map(ObjectIdentifier.init) == taker }) else {
                return nil // A queued wake for a removed copy.
            }
            return Set(1..<(layout.count + 1)).subtracting(runner.steps)
        }

        /// The drains asked for that have not ended. None: nothing can run until the next input.
        var draining = 0
    }

    private let state: Locked<State>
    /// The service calls of every actor that takes this machine's steps, with the app's gateway.
    let services: ServiceCalls

    /// Where every step of the actor and its members' actors gets its random picks.
    let picker: ChoicePicker
    /// Told each committed step, under the lock, right after it is published. Nil: nobody reads the run.
    private let observer: (@Sendable (CommittedStep<Machine>) -> Void)?

    init(_ machine: Machine, picker: ChoicePicker, gateway: (any Sendable)? = nil,
         observer: (@Sendable (CommittedStep<Machine>) -> Void)? = nil) {
        state = Locked(State(machine: machine))
        self.picker = picker
        services = ServiceCalls(gateway: gateway)
        self.observer = observer
    }

    /// The actors that take the machine's steps. Each is asked to drain after any other publishes a step.
    func join(_ parent: any SharedMachineDrainer) {
        state.withLock {
            $0.parent = parent
            $0.updateActors(self)
        }
    }

    var machine: Machine { state.withLock { $0.machine } }
    var stopReason: MachineActorError.StopReason? { state.withLock { $0.stopReason } }
    /// Whether a drain that was asked for has not ended: a step may still be in flight.
    var isDraining: Bool { state.withLock { $0.draining > 0 } }

    /// Takes one step of `run` under the lock: `input` when there is one, else the inside step the model picks of those
    /// `run` does not hold. Publishes the machine after it, then asks every actor but `taker` to drain, since the step
    /// may have given it one. Nil when there is no step, or the machine has stopped.
    func step(_ run: inout MachineRun<Machine>, input: Machine.Action?, by taker: some SharedMachineDrainer)
        throws -> (outputs: [Machine.Output], after: Machine)? {
        let picker = run, taker = ObjectIdentifier(taker)
        let taken = try state.withLock { state -> (run: MachineRun<Machine>, outcome: MachineRun<Machine>.Outcome,
                                                   woken: [any SharedMachineDrainer])? in
            guard state.stopReason == nil, let held = state.held(by: taker) else { return nil }
            var run = picker
            run.held = held
            let before = observer == nil ? nil : state.machine.snapshot
            let outcome: MachineRun<Machine>.Outcome
            if let input {
                // A member's request answered in place, inside the input's step, asks the run's gateway.
                outcome = try ServiceCalls.$current.withValue(services) { try run.input(input, to: state.machine) }
                state.machine = outcome.machine
            } else {
                guard let next = try run.take(&state.machine) else { return nil }
                switch next.taken {
                case .copy(let taken):
                    outcome = taken
                    state.machine = outcome.machine
                case .inPlace:
                    outcome = (machine: state.machine, requests: [])
                }
            }
            if let observer, let before {
                observer(CommittedStep(input: input, before: before, after: state.machine.snapshot))
            }
            state.updateActors(self)
            var woken: [any SharedMachineDrainer] = Array(state.members.values)
            if let parent = state.parent { woken.append(parent) }
            woken.removeAll { ObjectIdentifier($0) == taker }
            state.draining += woken.count
            return (run, outcome, woken)
        }
        guard let taken else { return nil }
        run = taken.run
        for drainer in taken.woken { Task { await drainer.drain() } }
        return (try taken.outcome.requests.map(Machine._liveOutput), taken.outcome.machine)
    }

    /// A run `runHeld` took: it passes from under the lock to the actor that asked for it, and nowhere else.
    struct HeldRun: Sendable {
        let steps: [(outputs: [Machine.Output], after: Machine)]
        let committed: Int
        let failure: (any Error)?
    }

    /// Takes the input and the inside steps after it on the model's own struct, under the lock, when the model has no
    /// linked member and the input runs in place (`LiveMachine._liveRunOnModel`). Nil, with nothing changed, otherwise; else
    /// each step's outputs with the machine after it, the steps taken and the error that ended the run, if any.
    func runHeld(_ input: Machine.Action?, by taker: some SharedMachineDrainer) -> HeldRun? {
        let taker = ObjectIdentifier(taker)
        return state.withLock { state -> HeldRun? in
            // Only the actor that holds the machine is told about its steps: nobody else needs waking.
            guard state.stopReason == nil, state.members.isEmpty,
                  state.parent.map({ ObjectIdentifier($0) == taker }) ?? true else { return nil }
            defer { state.updateActors(self) }
            var steps: [(outputs: [Machine.Output], after: Machine)] = []
            var committed = 0
            // A run someone watches hands over every step, also one that said nothing, so that each is told.
            var before = observer == nil ? nil : state.machine.snapshot
            do {
                // A service call's step reads the gateway's reply from the actor's service calls, and asks for one when
                // none is here, as the run on a copy does (`MachineRun.take`). A request answered in place asks the
                // gateway the run carries.
                let ran = try ServiceCalls.$current.withValue(services) {
                    try ChoicePicker.$current.withValue(picker) {
                        try state.machine._liveRunOnModel(input, admitted: true, everyStep: observer != nil, guarded: true,
                                                          committed: &committed) { outputs, after in
                            steps.append((outputs, after))
                            if let observer, let from = before {
                                let to = after.snapshot
                                observer(CommittedStep(input: steps.count == 1 ? input : nil, before: from, after: to))
                                before = to
                            }
                        }
                    }
                }
                return ran ? HeldRun(steps: steps, committed: committed, failure: nil) : nil
            } catch {
                return HeldRun(steps: steps, committed: committed, failure: error)
            }
        }
    }

    /// Asks `drainers` to drain, as `step` asks after it publishes a step.
    func wakeMembers() {
        let drainers = state.withLock { Array($0.members.values) }
        guard !drainers.isEmpty else { return }
        state.withLock { $0.draining += drainers.count }
        for drainer in drainers { Task { await drainer.drain() } }
    }

    /// A drain asked for by `step` has ended.
    func drained() {
        state.withLock { $0.draining -= 1 }
    }

    /// Stops the machine after a committed step: the steps taken stand, and every later call throws `stopped`.
    func stop(_ error: any Error) -> MachineActorError {
        let reason: MachineActorError.StopReason
        switch error {
        case MachineRunError.stillRunning(let steps): reason = .stillRunning(steps: steps)
        default: reason = .failed(String(describing: error))
        }
        state.withLock { state in
            if state.stopReason == nil { state.stopReason = reason }
        }
        return MachineActorError.stopped(reason)
    }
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
    public init(_ initial: Machine.State) async throws {
        try await self.init(machine: Machine.makeMachine(initial), handler: nil)
    }
}

extension MachineActor where Machine: UnconfiguredActorMachine, Machine.Gateway == NoServices {
    /// Starts the model from its declared state; `handler` receives its outputs.
    public init(_ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(), handler: handler)
    }

    /// Starts the model from `initial`, which must be one of its initial states; `handler` receives its outputs.
    public init(_ initial: Machine.State, _ handler: @escaping Handler) async throws {
        try await self.init(machine: Machine.makeMachine(initial), handler: handler)
    }
}

extension MachineActor where Machine: ConfiguredActorMachine, Machine.Output == Never, Machine.Gateway == NoServices {
    /// Starts the model with `configuration` from its declared state.
    public init(configuration: Machine.Configuration) async throws {
        try await self.init(machine: Machine.makeMachine(configuration: configuration), handler: nil)
    }

    /// Starts the model with `configuration` from `initial`, which must be one of its initial states.
    public init(_ initial: Machine.State, configuration: Machine.Configuration) async throws {
        try await self.init(machine: Machine.makeMachine(initial, configuration: configuration), handler: nil)
    }
}

extension MachineActor where Machine: ConfiguredActorMachine, Machine.Gateway == NoServices {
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
    public var state: Machine.State { shared.machine.state }
}

/// A model with members runs as an actor like any model. Its owned members run inside the run of each input; each
/// `@Linked` member runs on an actor of its own, and its outputs come back as later steps of the model's actor
/// (`settle()` waits for all of them).
extension SystemMachine: ActorMachine {
    public typealias Actor = MachineActor<Self>
    public typealias Gateway = Spec.Gateway

    public func _acceptsArguments(_ action: Action) throws -> Bool {
        try withSentIDs(action) { try inputCandidates().contains(action) }
    }

    func withSentIDs<Result>(_ action: Action, _ body: () throws -> Result) throws -> Result {
        guard !Self._systemCopyRoles.isEmpty, snapshot.configuration.pools.sizes.isEmpty,
              let call = try? Self._systemFormalCall(for: action) else { return try body() }
        var pools = MemberIDPools()
        pools.sent = call.arguments
        return try MemberIDPools.$current.withValue(pools, operation: body)
    }

    public func enabledActions() throws -> [Action] {
        var seen: Set<Action> = []
        var enabled: [Action] = []
        if let root = snapshot.owned {
            do {
                try visitOwned(root.value, selected: nil, inputsOnly: true) { event in
                    if case .step(let step) = event, seen.insert(step.action).inserted { enabled.append(step.action) }
                    return true
                }
            } catch let failure as MachineActionEvaluationFailure<Action> { throw failure.reason }
            return enabled
        }
        try Spec.visitInputs(at: snapshot.members, configuration: snapshot.configuration) { action, event in
            if case .step = event, seen.insert(action).inserted { enabled.append(action) }
        }
        return enabled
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
