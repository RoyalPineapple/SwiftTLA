import SwiftTLA
import SwiftTLAMacros
import Testing
import UpstreamParity

struct FingerprintWitnessSafetyTests {
    @Test("A fingerprint redirect is a table edge but cannot support a concrete finding")
    func collidedSuccessorDoesNotBecomeAConcreteLoop() throws {
        let start = try CollidingFingerprintMachine(generated: FingerprintCollisionModel.Machine.makeMachine())
        let fingerprint = try start.checkReport(properties: [.BeforeTerminal, .Terminal, .EventuallyTerminal],
                                                checkDeadlock: true, maximumStates: 3, stateComparison: .fingerprint64)
        guard case .exhausted(let graph) = fingerprint.outcome else {
            Issue.record("Expected the fingerprint table to merge the first successor with the start")
            return
        }
        #expect(graph.stateComparison == .fingerprint64)
        #expect(graph.fingerprintOmittedSnapshots)
        #expect(graph.transitions.count == 1)
        let redirected = try #require(graph.transitions[start.snapshot]?.first)
        #expect(redirected.target == start.snapshot)
        #expect(try start.successor(for: redirected.action, matching: redirected.target) == nil)

        let coverage = fingerprint.coverage
        #expect(coverage.context.traversal?.fingerprintOmittedSnapshots == true)
        #expect(coverage.unavailabilityReason(for: .BeforeTerminal) == .fingerprintOmittedSnapshots)
        #expect(coverage.deadlockUnavailabilityReason == .fingerprintOmittedSnapshots)
        #expect(coverage.goals[.Terminal] == .notReachedWithinTraversal)
        #expect(coverage.propertyResults[.Terminal]?.observed == nil)
        #expect(graph.temporalResults[.EventuallyTerminal]?.reason == .fingerprintOmittedSnapshots)
        #expect(graph.temporalResults[.EventuallyTerminal]?.witness == nil)
        #expect(!fingerprint.description.contains("Checked fair cycle"))

        let exact = try start.checkReport(properties: [.BeforeTerminal], checkDeadlock: false, maximumStates: 3,
                                          stateComparison: .exact)
        guard case .counterexample(let violation) = exact.outcome else {
            Issue.record("Exact search must keep the middle snapshot and reach the terminal violation")
            return
        }
        #expect(violation.trace.map(\.state.complete.state.value) == [0, 1, 2])
        #expect(violation.violations == [.invariant(.BeforeTerminal)])
        #expect(try start.replay(violation).snapshot.complete.state.value == 2)
    }

    @Test("A violation at the actual collided arrival retains its real transition")
    func collisionPreservesObservedViolation() throws {
        let start = try CollidingFingerprintMachine(generated: FingerprintCollisionModel.Machine.makeMachine())
        let result = try start.checkReport(properties: [.BeforeMiddle], checkDeadlock: false, maximumStates: 3,
                                           stateComparison: .fingerprint64)
        guard case .counterexample(let violation) = result.outcome else {
            Issue.record("The invariant fails at the reached middle state even when its fingerprint is already present")
            return
        }
        #expect(violation.trace.map(\.state.complete.state.value) == [0, 1])
        #expect(violation.violations == [.invariant(.BeforeMiddle)])
        #expect(try start.replay(violation).snapshot.complete.state.value == 1)
    }

    @Test("A collided search cannot supply exact completion, and an exact request finds the hidden state")
    func collisionCannotSatisfyAnExactRequest() throws {
        let hashed = try CollidingFingerprintScenario().checkReport(maximumStates: 3, stateComparison: .fingerprint64)
        #expect(hashed.coverage.stopReason == .exhausted)
        #expect(hashed.coverage.context.traversal?.distinctStates == 1)
        #expect(hashed.selectionSummary == .undetermined)
        guard case .insufficient(let reasons) = hashed.coverage.exactExplorationEvidence(requiring: [.BeforeTerminal]) else {
            Issue.record("Issued exact completion for a search that lost two of three states")
            return
        }
        #expect(reasons == [.fingerprintComparison, .propertiesUndetermined([.BeforeTerminal])])

        let exact = try CollidingFingerprintScenario().checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(exact.stateComparison == .exact)
        #expect(exact.propertyResults[.BeforeTerminal]?.observed == .violated)
        #expect(exact.selectionSummary == .failed)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.BeforeTerminal]) == [.searchStopped(.counterexample)])
    }

    @Test("A graph that lost snapshots to a collision is not exported as a complete full-state run")
    func collidedGraphIsNotExportedAsComplete() throws {
        typealias Scenario = FingerprintCollisionModel.Machine.ValidationScenario
        let rendered = try compiledFixture(FingerprintCollisionModel.self, in: "FingerprintWitnessSafetyTests.swift")
            .render(validation: Scenario.run("collision", checking: [.BeforeTerminal], deadlock: nil))
        let start = try CollidingFingerprintMachine(generated: FingerprintCollisionModel.Machine.makeMachine())
        let report = try start.checkReport(properties: [.BeforeTerminal], checkDeadlock: false, maximumStates: 3,
                                           stateComparison: .fingerprint64)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the fingerprint table to hide the terminal violation")
            return
        }
        #expect(graph.fingerprintOmittedSnapshots)
        #expect(throws: NativeValidationRunnerError.unavailable("distinct snapshots share a fingerprint")) {
            try NativeModelRun(graph, rendered: rendered)
        }
    }
}

@TLAModel
struct FingerprintCollisionModel {
    var value = 0

    @Action("advance") mutating func advance() {
        require(value < 2)
        value += 1
    }

    @Invariant("BeforeMiddle") var beforeMiddle: Bool { value == 0 }
    @Invariant("BeforeTerminal") var beforeTerminal: Bool { value < 2 }
    @Reachable("Terminal") var terminal: Bool { value == 2 }
    @Temporal("EventuallyTerminal") var eventuallyTerminal: TemporalProperty { .eventually(value == 2) }
    @Fairness var progress: FairnessRule<Action> { .weak(.next) }
}

private struct CollidingFingerprintScenario: ModelValidationScenario {
    typealias Machine = CollidingFingerprintMachine
    typealias Property = Machine.Property

    let name = "collision"
    let displayName = "Collision"
    let compilationIdentity = ""
    let behavior = ModelBehavior.specification
    let checking = ModelChecks<Property>(properties: [.BeforeTerminal], checkDeadlock: false)
    let expectations: [Property: ValidationExpectation] = [.BeforeTerminal: .satisfied]
    let deadlockExpectation: ValidationExpectation? = nil
    let enumeratesAllInitialStates = true
    var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

    func initialMachines() throws -> [Machine] { [.init(generated: try Machine.Generated.makeMachine())] }
}

/// The test changes the fingerprint only. Snapshot equality, actions, and checks all use the generated machine.
private struct CollidingFingerprintMachine: GeneratedModelMachine {
    typealias Generated = FingerprintCollisionModel.Machine
    typealias Action = Generated.Action
    typealias Property = Generated.Property
    typealias CheckingRegisters = Generated.CheckingRegisters
    typealias Predicate = @Sendable (Snapshot, Snapshot) throws -> Bool

    struct Snapshot: Hashable, Sendable {
        let complete: Generated.Snapshot
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }

    let generated: Generated
    var state: Generated.State { generated.state }
    var snapshot: Snapshot { .init(complete: generated.snapshot) }
    static var formalPropertyNames: [Property: String] { Generated.formalPropertyNames }
    static var propertyDisplayNames: [Property: String] { Generated.propertyDisplayNames }
    static var checksDeadlock: Bool { Generated.checksDeadlock }
    static var invariantProperties: [Property] { Generated.invariantProperties }
    static var reachabilityProperties: [Property] { Generated.reachabilityProperties }
    static var refinementProperties: [Property] { [] }

    func hasSameConfiguration(as other: Self) -> Bool { generated.hasSameConfiguration(as: other.generated) }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { try generated.formalProjection(of: snapshot.complete) }
    func formalCall(for action: Action) throws -> FormalActionCall { try generated.formalCall(for: action) }
    func assumptionsHold() throws -> Bool { try generated.assumptionsHold() }
    func satisfiesStateConstraint() throws -> Bool { try generated.satisfiesStateConstraint() }
    func initialCheckingRegisters() throws -> CheckingRegisters { try generated.initialCheckingRegisters() }
    func actionCandidates() throws -> [Action] { try generated.actionCandidates() }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        try generated.matchedReachabilityProperties(checking: checking)
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        try generated.violatedInvariants(checking: checking, atLevel: level)
    }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<Predicate>] {
        try generated.temporalProperties(checking: checking).mapValues { condition in
            condition.map { predicate -> Predicate in
                { source, target in try predicate(source.complete, target.complete) }
            }
        }
    }
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] {
        try generated.fairnessConditions().map { scope in
            let changes = scope.changes.map { predicate -> Predicate in
                { source, target in try predicate(source.complete, target.complete) }
            }
            return (name: scope.name, isStrong: scope.isStrong, matches: scope.matches, changes: changes)
        }
    }
    func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property>) throws
        -> [Property: RefinementFailure<Snapshot, Action>] { [:] }
    func successors() throws -> [(action: Action, machine: Self)] {
        try generated.successors().map { ($0.action, Self(generated: $0.machine)) }
    }
    func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                         _ visit: (Action, Self) throws -> Bool) throws -> Bool {
        try generated.visitSuccessors(checking: &context) { action, machine in try visit(action, .init(generated: machine)) }
    }
    func visitValidationOutcomes(checking context: inout CheckingContext<CheckingRegisters>,
                                 _ visit: (Action, Self) throws -> Bool,
                                 onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> Bool) throws -> Bool {
        try generated.visitValidationOutcomes(checking: &context, { action, machine in
            try visit(action, .init(generated: machine))
        }, onEvaluationFailure: onEvaluationFailure)
    }
}
