@testable import CheckFixtures
import Testing
@testable import SwiftTLA

/// One action with four choices. The two failures leave valid siblings on both sides.
private struct OrderedChoiceProbe: StateMachine {
    typealias Action = ExplorationDriverProbe.Action
    typealias Property = ExplorationDriverProbe.Property
    typealias Failure = ExplorationDriverProbe.Failure
    typealias Snapshot = Int

    let snapshot: Int
    let expansions: Locked<[Int]>
    let attempts: Locked<[Int]>
    var refuseReply = false
    var readsLevel = false
    var parallel = false
    let stateReads = Locked<[Int]>([])
    let decisions = Locked<[Bool]>([])

    static var hasActionConstraint: Bool { true }
    static var formalPropertyNames: [Property: String] { [.allowed: "Allowed", .reachedTerminal: "ReachedTerminal"] }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { true }
    static var invariantProperties: [Property] { [.allowed] }
    static var reachabilityProperties: [Property] { [.reachedTerminal] }
    static var refinementProperties: [Property] { [] }

    func initialCheckingRegisters() throws {}
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint() throws -> Bool {
        stateReads.withLock { $0.append(snapshot) }
        return true
    }
    func satisfiesActionConstraint(to successor: Self, checking context: inout CheckingContext<Void>) throws -> Bool {
        guard parallel else { return true }
        return decisions.withLock { decisions in
            let accepts = decisions.count == 1
            decisions.append(accepts)
            return accepts
        }
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        checking.contains(.allowed) && snapshot == 1 ? [.allowed] : []
    }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }

    func visitValidationOutcomes(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
        expansions.withLock { $0.append(snapshot) }
        if readsLevel { _ = context.level }
        guard snapshot == 0 else { return false }
        if parallel {
            let arrival = Self(snapshot: 1, expansions: expansions, attempts: attempts)
            for _ in 0..<3 {
                if try !visit(.advance, arrival) { break }
            }
            return true
        }
        if refuseReply {
            try _forEachAuthoredSuccessor(of: 0, { _ in
                if try !_oneOf([false, true]) {
                    _ = try _serviceAnswer([false], site: "poll") { _ in false }
                    throw Refusal(reason: "wait")
                }
            }, { _ in _ = try visit(.advance, self) })
            return true
        }
        var found = false
        do {
            try _forEachAuthoredSuccessor(of: 0, onEvaluationFailure: { reason in
                if try !onEvaluationFailure(.advance, reason) { throw Stop() }
            }, { value in
                value = try _oneOf([1, 2, 3, 4])
                let chosen = value
                attempts.withLock { $0.append(chosen) }
                if value == 2 { throw NativeMachineEvaluationError.divisionByZero }
                if value == 4 { throw NativeMachineEvaluationError.emptySequence }
            }, { value in
                found = true
                let successor = Self(snapshot: value, expansions: expansions, attempts: attempts)
                if try !visit(.advance, successor) { throw Stop() }
            })
        } catch is Stop {}
        return found
    }

    private struct Stop: Error {}
    func actionCandidates() throws -> [Action] { throw Failure.unexpectedBoundary }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedBoundary }
    func visitSuccessors(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool) throws -> Bool { throw Failure.unexpectedBoundary }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw Failure.unexpectedBoundary }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Failure.unexpectedBoundary }
}

struct OrderedValidationVisitorTests {
    private func start() -> OrderedChoiceProbe {
        .init(snapshot: 0, expansions: Locked([]), attempts: Locked([]))
    }

    @Test("The validator visits mixed choices in order and expands each admitted state exactly once",
          arguments: [false, true], [false, true])
    func visitsMixedChoices(stopOnViolation: Bool, watchingServices: Bool) throws {
        let root = start()
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [], checkDeadlock: false)
        if watchingServices { checks.serviceReplies = ServiceReplyEvidence() }
        var outcomes: [Result<Int, NativeMachineEvaluationError>] = []
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 3,
            checking: checks, stopOnViolation: stopOnViolation) { event in
            switch event {
            case .state(_, let state, false, _, _): outcomes.append(.success(state))
            case .evaluationFailure(let source, let action, let reason):
                #expect(source == 0 && action == .advance)
                outcomes.append(.failure(reason))
            default: break
            }
        }
        #expect(summary.firstEvaluationFailure == .divisionByZero)
        #expect(summary.completion == .evaluationFailure(.divisionByZero))
        #expect(summary.edges == (stopOnViolation ? 1 : 2))
        let prefix: [Result<Int, NativeMachineEvaluationError>] = [.success(1), .failure(.divisionByZero)]
        #expect(outcomes == (stopOnViolation ? prefix : prefix + [.success(3), .failure(.emptySequence)]))
        #expect(root.expansions.withLock { $0 } == (stopOnViolation ? [0] : [0, 1, 3]))
        #expect(root.attempts.withLock { $0 } == (stopOnViolation ? [1, 2] : [1, 2, 3, 4]))
    }

    @Test("A refused service choice cannot turn a later ordinary self-loop into a repeated reply")
    func refusedReply() throws {
        var root = start()
        root.refuseReply = true
        var context = CheckingContext(registers: ())
        let replies = ServiceReplyEvidence()
        var emitted = 0
        _ = try replies.visit(root, checking: &context, { _, _ in
            emitted += 1
            return true
        }, onEvaluationFailure: { _, reason in throw reason })
        #expect(emitted == 1)
        #expect(!replies.stutters)
    }

    @Test("Constrained generation reaches the first failure, but admission stops on the earlier violation")
    func preservesEarlierViolation() throws {
        let root = start()
        let summary = try CheckerRun.run(initialMachines: [root], maximumStates: 3,
            checking: .init(properties: [.allowed], checkDeadlock: false), stopOnViolation: true) { _ in }
        #expect(summary.completion == .decisiveViolation)
        #expect(summary.firstEvaluationFailure == nil)
        #expect(root.attempts.withLock { $0 } == [1, 2])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("A partially failed initializer still expands each successful start once and keeps the first reason")
    func preservesInitialFailure() throws {
        let root = start()
        let result = try CheckerRun.run(initialOutcomes: .init(states: [root, root], failures: [
            .init(site: .initializer(0), failure: .noMatchingCase,
                  projectingBefore: { try TLAStateProjection(validating: []) })
        ]), maximumStates: 3, checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(result.completion == .evaluationFailure(.noMatchingCase))
        #expect(result.initialStates == 1 && result.states == 3 && result.edges == 2)
        #expect(root.expansions.withLock { $0 } == [0, 1, 3])
    }

    @Test("An interrupted physical row is never expanded again to fill its suffix")
    func interruptedCapture() throws {
        let root = start()
        let rows = RunObservations<OrderedChoiceProbe>()
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [.allowed], checkDeadlock: false)
        checks.serviceReplies = ServiceReplyEvidence(recording: rows)
        let result = try CheckerRun.run(initialMachines: [root], maximumStates: 3, checking: checks,
                                         stopOnViolation: true) { _ in }
        #expect(result.completion == .decisiveViolation)
        let prefix = try #require(rows.captured(from: root))
        #expect(prefix.moves.map { $0.next.snapshot } == [1])
        #expect(!prefix.complete)
        checks.serviceReplies?.complete()
        #expect(checks.serviceReplies?.answer == nil)
        let rest = try rows.row(from: root)
        #expect(rest == nil)
        #expect(root.expansions.withLock { $0 } == [0])
        #expect(root.attempts.withLock { $0 } == [1, 2])
    }

    @Test("Repeated concrete requests share an ordered row and cannot borrow a traversal-dependent answer")
    func concreteRows() throws {
        var root = start()
        root.refuseReply = true
        let rows = RunObservations<OrderedChoiceProbe>()
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [], checkDeadlock: false)
        checks.serviceReplies = ServiceReplyEvidence(recording: rows)
        _ = try CheckerRun.run(initialMachines: [root], maximumStates: 3, checking: checks,
                               stopOnViolation: false) { _ in }
        let supplied = try rows.row(from: root)
        let row = try #require(supplied)
        #expect(row.moves.map { $0.next.snapshot } == [0])
        #expect(row.moves.allSatisfy { !$0.answered })
        let arrival = OrderedChoiceProbe(snapshot: 1, expansions: root.expansions, attempts: root.attempts)
        #expect(rows.captured(from: arrival) == nil)
        let requested = try rows.row(from: arrival)
        let leaf = try #require(requested)
        #expect(leaf.complete && leaf.moves.isEmpty)
        _ = try rows.row(from: root)
        _ = try rows.row(from: arrival)
        #expect(root.expansions.withLock { $0 } == [0, 1])

        var reading = start()
        reading.refuseReply = true
        reading.readsLevel = true
        let dependent = RunObservations<OrderedChoiceProbe>()
        checks.serviceReplies = ServiceReplyEvidence(recording: dependent)
        _ = try CheckerRun.run(initialMachines: [reading], maximumStates: 3, checking: checks,
                               stopOnViolation: false) { _ in }
        #expect(dependent.captured(from: reading)?.complete == true)
        let stale = try dependent.row(from: reading)
        #expect(stale == nil)
        #expect(reading.expansions.withLock { $0 } == [0])
    }

    @Test("The linked slot and output batch reach both observers in physical callback order")
    func preservesLinkedRecorder() throws {
        typealias Bell = LinkedDoorbell.Machine
        let rows = RunObservations<Bell>()
        let evidence = ServiceReplyEvidence(recording: rows)
        func inspect(_ source: Bell) throws -> [RunObservations<Bell>.Move] {
            let recorded = Locked<[(Int?, [TransitionEffectObservation])]>([])
            var context = CheckingContext(registers: try source.initialCheckingRegisters())
            context.linkedStepRecorder = { inside, batch in recorded.withLock { $0.append((inside, batch)) } }
            _ = try evidence.visit(source, checking: &context, { _, _ in true },
                onEvaluationFailure: { _, reason in throw reason })
            let row = try #require(rows.captured(from: source))
            let events = recorded.withLock { $0 }
            #expect(row.complete)
            #expect(row.moves.map(\.inside) == events.map { $0.0 })
            #expect(row.moves.map(\.outputs) == events.map { $0.1 })
            context.linkedStepRecorder?(nil, [])
            #expect(recorded.withLock { $0.count } == events.count + 1)
            return row.moves
        }
        let inputs = try inspect(Bell.makeMachine())
        let press = try #require(inputs.first { $0.inside == nil })
        let questions = try inspect(press.next)
        let delivery = try #require(questions.first { $0.inside == 2 })
        let answers = try inspect(delivery.next)
        let reply = try #require(answers.first { $0.inside == 1 })
        #expect(reply.outputs.count == 1)
        let said = try reply.said
        #expect(said)
    }

    @Test("Equal endpoints and equal labels retain three admissions in callback order")
    func parallelPermissions() throws {
        var root = start()
        root.parallel = true
        let rows = RunObservations<OrderedChoiceProbe>()
        var checks = ModelChecks<OrderedChoiceProbe.Property>(properties: [], checkDeadlock: false)
        checks.serviceReplies = ServiceReplyEvidence(recording: rows)
        let result = try CheckerRun.run(initialMachines: [root], maximumStates: 2, checking: checks,
                                         stopOnViolation: false) { _ in }
        #expect(result.edges == 1)
        let generated = try rows.row(from: root)
        let row = try #require(generated)
        #expect(row.moves.map { $0.next.snapshot } == [1, 1, 1])
        #expect(row.moves.map { $0.actionPermitted } == [false, true, false])
        let first = try rows.holds(root)
        #expect(first)
        for move in row.moves {
            let held = try rows.holds(move.next)
            #expect(held)
        }
        #expect(root.stateReads.withLock { $0 } == [0])
        #expect(row.moves[1].next.stateReads.withLock { $0 } == [1])
        #expect(root.decisions.withLock { $0 } == [false, true, false])
        #expect(root.expansions.withLock { $0 } == [0, 1])
    }
}
