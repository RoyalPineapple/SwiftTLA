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
    func satisfiesStateConstraint() throws -> Bool { true }
    func satisfiesActionConstraint(to successor: Self, checking context: inout CheckingContext<Void>) throws -> Bool {
        true
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        checking.contains(.allowed) && snapshot == 1 ? [.allowed] : []
    }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }

    func visitValidationOutcomes(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool,
        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
        expansions.withLock { $0.append(snapshot) }
        guard snapshot == 0 else { return false }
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
        let summary = try MachineValidator.run(initialMachines: [root], maximumStates: 3,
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
        let summary = try MachineValidator.run(initialMachines: [root], maximumStates: 3,
            checking: .init(properties: [.allowed], checkDeadlock: false), stopOnViolation: true) { _ in }
        #expect(summary.completion == .decisiveViolation)
        #expect(summary.firstEvaluationFailure == nil)
        #expect(root.attempts.withLock { $0 } == [1, 2])
        #expect(root.expansions.withLock { $0 } == [0])
    }

    @Test("A partially failed initializer still expands each successful start once and keeps the first reason")
    func preservesInitialFailure() throws {
        let root = start()
        let result = try MachineValidator.run(initialOutcomes: .init(states: [root, root], failures: [
            .init(site: .initializer(0), failure: .noMatchingCase,
                  projectingBefore: { try TLAStateProjection(validating: []) })
        ]), maximumStates: 3, checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(result.completion == .evaluationFailure(.noMatchingCase))
        #expect(result.initialStates == 1 && result.states == 3 && result.edges == 2)
        #expect(root.expansions.withLock { $0 } == [0, 1, 3])
    }
}
