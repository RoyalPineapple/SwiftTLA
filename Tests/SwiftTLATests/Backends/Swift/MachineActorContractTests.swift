import Testing
@testable import SwiftTLA
import SwiftTLAMacros

/// A value handlers on another isolation can write and a test can read.
private typealias HandlerLog<Value: Sendable> = Locked<Value>

/// The generated countdown owns every step. Only the handler's state projection
/// fails on its first read, between publication of .began and the first tick.
private struct InterruptedCountdown: ActorMachine {
    enum Fault: Error { case publication, unexpectedCheck }
    enum Property: Hashable, CaseIterable, Sendable {}
    typealias Action = BudgetCountdown.Action
    typealias Output = BudgetCountdown.Output

    var countdown: BudgetCountdown
    var _swiftTLATurns = _TurnMemory()
    let reads: Locked<[Int]>
    var snapshot: Int { countdown.remaining }
    var _liveState: Int {
        get throws {
            let count = reads.withLock { values in
                values.append(snapshot)
                return values.count
            }
            if count == 1 { throw Fault.publication }
            return snapshot
        }
    }

    mutating func _liveRunOnModel(_ action: Action?, cursor: _AuthoredCursor, services: ServiceCalls?, admitted: Bool, everyStep: Bool,
                                  schedule: inout _TurnOrder, deliver: ([Output], Self) throws -> Void) throws {
        let log = reads
        try countdown._liveRunOnModel(action, cursor: cursor, services: services, admitted: admitted, everyStep: everyStep,
                                      schedule: &schedule) { batch, after in
            try deliver(batch, Self(countdown: after, reads: log))
        }
    }

    static func _liveOutput(_ request: TransitionEffectObservation) throws -> Output { try BudgetCountdown._liveOutput(request) }
    static func _isInput(_ action: Action) -> Bool { BudgetCountdown._isInput(action) }
    func _acceptsArguments(_ action: Action) throws -> Bool { try countdown._acceptsArguments(action) }
    func isEnabled(_ action: Action) throws -> Bool { try countdown.isEnabled(action) }
    func enabledActions() throws -> [Action] { try countdown.enabledActions() }

    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] { [:] }
    static var propertyDisplayNames: [Property: String] { [:] }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }
    func hasSameConfiguration(as other: Self) -> Bool { countdown.start == other.countdown.start }
    func assumptionsHold() throws -> Bool { throw Fault.unexpectedCheck }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        throw Fault.unexpectedCheck
    }
    func fairnessConditions() throws -> [MachineFairnessCondition<Int, Action>] { throw Fault.unexpectedCheck }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        throw Fault.unexpectedCheck
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws { throw Fault.unexpectedCheck }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        throw Fault.unexpectedCheck
    }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        throw Fault.unexpectedCheck
    }
    func actionCandidates() throws -> [Action] { throw Fault.unexpectedCheck }
    func successors() throws -> [(action: Action, machine: Self)] { throw Fault.unexpectedCheck }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws { throw Fault.unexpectedCheck }
    func formalProjection(of snapshot: Int) throws -> TLAStateProjection { throw Fault.unexpectedCheck }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Fault.unexpectedCheck }
}

/// The contracts of `MachineActor`: what a refusal changes, what a stopped run leaves, and how startup meets a reply.
@Suite("Machine actor contracts")
struct MachineActorContractTests {
    /// The step budget of one run, as the running model counts it.
    private let budget = SystemScheduling.maximumInsideSteps()

    private func countdown(_ start: Int, _ outputs: HandlerLog<[BudgetCountdown.Output]>) async throws -> BudgetCountdown.Actor {
        try await BudgetCountdown.Actor(configuration: .init(start: start)) { output, _, _ in
            outputs.withLock { $0.append(output) }
        }
    }

    @Test func inputPublicationFailureStopsActorBeforeFirstTick() async throws {
        let reads = Locked<[Int]>([])
        let machine = InterruptedCountdown(countdown: try BudgetCountdown(configuredWith: .init(start: 1)), reads: reads)
        let actor = try await MachineActor(machine: machine) { _, _, _ in Issue.record("Projection failed before delivery") }
        let stopped = MachineActorError.stopped(.failed("publication"))
        await #expect(throws: stopped) { try await actor.send(.go) }
        await #expect(throws: stopped) { try await actor.settle() }
        await #expect(throws: stopped) { try await actor.send(.go) }
        #expect(reads.withLock { $0 } == [1])
        #expect(try await actor.model == 1)
    }

    @MainActor
    @Test func inputPublicationFailureLeavesSessionAvailable() throws {
        let reads = Locked<[Int]>([])
        let machine = InterruptedCountdown(countdown: try BudgetCountdown(configuredWith: .init(start: 0)), reads: reads)
        var outputs: [BudgetCountdown.Output] = []
        let session = machine.connect { output, _ in outputs.append(output) }
        #expect(throws: InterruptedCountdown.Fault.publication) { try session.send(.go) }
        #expect(outputs.isEmpty)
        try session.send(.go)
        #expect(outputs == [.began])
        #expect(reads.withLock { $0 } == [0, 0])
    }

    @Test("A run of exactly the budget, or one less, reaches quiet")
    func runWithinBudgetEnds() async throws {
        for start in [budget - 1, budget] {
            let outputs = HandlerLog<[BudgetCountdown.Output]>([])
            let actor = try await countdown(start, outputs)
            try await actor.send(.go)
            #expect(await actor.state.remaining == 0)
            #expect(outputs.withLock { $0 } == [.began])
        }
    }

    @Test("A run one step over the budget stops the actor; its steps and their outputs stand, delivered once")
    func runOverBudgetStops() async throws {
        let outputs = HandlerLog<[BudgetCountdown.Output]>([])
        let actor = try await countdown(budget + 1, outputs)
        await #expect(throws: MachineActorError.stopped(.stillRunning(steps: budget))) {
            try await actor.send(.go)
        }
        // The input and the budget's inside steps were committed: one tick is left.
        #expect(await actor.state.remaining == 1)
        #expect(outputs.withLock { $0 } == [.began])
        // A stopped actor takes no input again, and delivers nothing more.
        await #expect(throws: MachineActorError.stopped(.stillRunning(steps: budget))) {
            try await actor.send(.go)
        }
        #expect(outputs.withLock { $0 } == [.began])
    }

    @Test("A refused input changes nothing, makes no output, and does not stop the actor")
    func refusalChangesNothing() async throws {
        let seen = HandlerLog<[StartupWriter.Output]>([])
        let actor = try await StartupWriter.Actor { output, _, _ in seen.withLock { $0.append(output) } }
        try await actor.send(.writerStarted)
        let before = await actor.state
        await #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "ready && !started does not hold")) {
            try await actor.send(.writerStarted)
        }
        #expect(await actor.state == before)
        #expect(seen.withLock { $0 } == [.startWriter])
        #expect(try await actor.isEnabled(.writerStarted) == false)
    }

    @Test("An input outside its domain is refused before any step")
    func outOfDomainIsRefused() async throws {
        let actor = try await DomainCounter.Actor()
        await #expect(throws: MachineActorError.outOfDomain) {
            try await actor.send(.add(amount: 5))
        }
        #expect(await actor.state.total == 0)
        // The actor is not stopped: an input in the domain is still taken.
        try await actor.send(.add(amount: 3))
        #expect(await actor.state.total == 3)
    }

    @Test("A reply sent during startup waits until every startup turn has run, and is taken once")
    func startupReplyWaitsForStartup() async throws {
        let seen = HandlerLog<[(StartupWriter.Output, Bool)]>([])
        let replied = HandlerLog<Task<Void, any Error>?>(nil)
        let actor = try await StartupWriter.Actor { output, state, inbox in
            seen.withLock { $0.append((output, state.ready)) }
            // The service answers at once, with no sleep: the reply is queued while startup is still running.
            replied.withLock { $0 = Task { try await inbox.send(.writerStarted) } }
        }
        // Startup ran both turns before the initializer returned.
        let afterStartup = await actor.state
        #expect(afterStartup.asked && afterStartup.ready)
        // The output was seen once, with the state after the step that made it (not yet ready).
        #expect(seen.withLock { $0.map(\.0) } == [.startWriter])
        #expect(seen.withLock { $0.map(\.1) } == [false])
        let reply = try #require(replied.withLock { $0 })
        try await reply.value
        #expect(await actor.state.started)
        // Taken once: a second reply is refused.
        await #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "ready && !started does not hold")) {
            try await actor.send(.writerStarted)
        }
    }

    @Test("A startup stopped after its first output throws, and a pending reply gets stopped too")
    func stoppedStartupStopsTheReply() async throws {
        let seen = HandlerLog<[StartupCountdown.Output]>([])
        let replied = HandlerLog<Task<Void, any Error>?>(nil)
        await #expect(throws: MachineActorError.stopped(.stillRunning(steps: budget))) {
            _ = try await StartupCountdown.Actor(configuration: .init(start: budget + 1)) { output, _, inbox in
                seen.withLock { $0.append(output) }
                replied.withLock { $0 = Task { try await inbox.send(.writerStarted) } }
            }
        }
        #expect(seen.withLock { $0 } == [.startWriter])
        let reply = try #require(replied.withLock { $0 })
        await #expect(throws: MachineActorError.stopped(.stillRunning(steps: budget))) { try await reply.value }
    }
}
