@_spi(Checking) import SwiftTLA
import SwiftTLAMacros
import Testing

struct FingerprintWitnessSafetyTests {
    @Test("A fingerprint redirect is a table edge but cannot support a concrete finding")
    func collidedSuccessorDoesNotBecomeAConcreteLoop() throws {
        let start = try CollidingFingerprintMachine(generated: FingerprintCollisionModel(configuredWith: .init()))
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
        #expect(violation.trace.map(\.state.complete.value) == [0, 1, 2])
        #expect(violation.violations == [.invariant(.BeforeTerminal)])
        #expect(try concreteEnd(of: violation, from: start).snapshot.complete.value == 2)
    }

    @Test("A violation at the actual collided arrival retains its real transition")
    func collisionPreservesObservedViolation() throws {
        let start = try CollidingFingerprintMachine(generated: FingerprintCollisionModel(configuredWith: .init()))
        let result = try start.checkReport(properties: [.BeforeMiddle], checkDeadlock: false, maximumStates: 3,
                                           stateComparison: .fingerprint64)
        guard case .counterexample(let violation) = result.outcome else {
            Issue.record("The invariant fails at the reached middle state even when its fingerprint is already present")
            return
        }
        #expect(violation.trace.map(\.state.complete.value) == [0, 1])
        #expect(violation.violations == [.invariant(.BeforeMiddle)])
        #expect(try concreteEnd(of: violation, from: start).snapshot.complete.value == 1)
    }

    /// Follows each reported step through a real successor with the same action and complete snapshot.
    private func concreteEnd<Machine: StateMachine>(of witness: SafetyCounterexample<Machine>, from start: Machine) throws -> Machine {
        var current = start
        for step in witness.transitions {
            let action = try #require(step.action)
            current = try #require(try current.successor(for: action, matching: step.after))
        }
        return current
    }
}

@Fair
@TLAModel
struct FingerprintCollisionModel {
    private(set) var value = 0

    @Action mutating func advance() throws {
        try #when(value < 2)
        value += 1
    }

    @TLAName("BeforeMiddle") @Invariant var beforeMiddle: Bool { value == 0 }
    @TLAName("BeforeTerminal") @Invariant var beforeTerminal: Bool { value < 2 }
    @TLAName("Terminal") @Reachable var terminal: Bool { value == 2 }
    @TLAName("EventuallyTerminal") @Temporal var eventuallyTerminal: TemporalProperty { .eventually(value == 2) }
}

/// The test changes the fingerprint only. Snapshot equality, actions, and checks all use the generated machine.
private struct CollidingFingerprintMachine: GeneratedModelMachine {
    typealias Generated = FingerprintCollisionModel
    typealias Action = Generated.Action
    typealias Property = Generated.Property

    typealias Predicate = @Sendable (Snapshot, Snapshot) throws -> Bool

    struct Snapshot: Hashable, Sendable {
        let complete: Generated
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }

    let generated: Generated
    var snapshot: Snapshot { .init(complete: generated.snapshot) }
    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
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
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool {
        try generated.satisfiesStateConstraint(reading: query)
    }

    func actionCandidates() throws -> [Action] { try generated.actionCandidates() }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        try generated.matchedReachabilityProperties(checking: checking, reading: query)
    }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        try generated.violatedInvariants(checking: checking, atLevel: level, reading: query)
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
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func successors() throws -> [(action: Action, machine: Self)] {
        try generated.successors().map { ($0.action, Self(generated: $0.machine)) }
    }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        try generated.visitOutcomes(for: selected, resuming: cursor) { outcome in
            switch outcome {
            case .attempt(let action): return try visit(.attempt(action))
            case .capacityRejected(let action): return try visit(.capacityRejected(action))
            case .step(let move):
                return try visit(.step(.init(action: move.action, successor: .init(generated: move.successor),
                    inside: move.inside, outputs: move.outputs, reply: move.reply,
                    branch: move.branch)))
            }
        }
    }
}
