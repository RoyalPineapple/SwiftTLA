import SwiftTLACheckedModel
import SwiftTLAExport
import ModelRunSupport
import Testing
@_spi(Checking) @testable import SwiftTLA

private struct MissingConstraint: StateMachine {
    enum Action: Hashable, Sendable { case stay }
    enum Property: Hashable, CaseIterable, Sendable {}
    let snapshot = 0

    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var actionConstraintNames: [String] { ["Bound"] }
    static var formalPropertyNames: [Property: String] { [:] }
    static var propertyDisplayNames: [Property: String] { [:] }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { true }
    func fairnessConditions() throws -> [MachineFairnessCondition<Int, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func actionCandidates() throws -> [Action] { [.stay] }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        if try visit(.attempt(.stay)) { _ = try visit(.step(.init(action: .stay, successor: self))) }
    }
    func formalProjection(of snapshot: Int) throws -> TLAStateProjection { try .init(validating: []) }
    func formalCall(for action: Action) throws -> FormalActionCall { .init(name: "Stay") }
}

@Suite("Action-constrained checking")
struct ActionConstraintCheckingTests {
    @Test("An unimplemented constraint fails admission with the model and declared constraint names")
    func missingActionConstraint() throws {
        let start = MissingConstraint()
        #expect(try start.successors(for: .stay).count == 1)
        let missing = ExplorationError.missingActionConstraintImplementation(model: "MissingConstraint", names: ["Bound"])
        #expect(throws: missing) { try start.satisfiesActionConstraint(to: start) }
        #expect(throws: missing) {
            _ = try ReachabilityGraph(initialMachines: [start], maximumStates: 2,
                checking: .init(properties: [], checkDeadlock: false))
        }
    }

    @Test("The generated machine keeps executable successors while both native checkers exclude transitions")
    func filtersExplorationWithoutChangingExecution() throws {
        var application = try ActionConstrainedCounter(configuredWith: .init())
        #expect(application.count == 0)
        try application.step(.advance)
        try application.step(.advance)
        #expect(application.count == 2)

        let initial = try ActionConstrainedCounter(configuredWith: .init())
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4,
            checking: .init(properties: [], checkDeadlock: true))
        #expect(Set(graph.transitions.keys.map { $0.count }) == [0, 1])
        #expect(graph.transitions.values.flatMap { $0 }.count == 1)
        #expect(graph.deadlockedStates.isEmpty)

        let result = try CheckerRun.run(initialMachines: [initial], maximumStates: 4,
            checking: .init(properties: [], checkDeadlock: true), stopOnViolation: false) { _ in }
        #expect(result.states == 2)
        #expect(result.edges == 1)
        #expect(!result.deadlockFound)
        if case .exhausted = result.completion {} else { Issue.record("Native checking stopped early") }
    }

    @Test("The generated TLA and TLC configuration carry the same transition bound")
    func rendersFormalActionConstraint() throws {
        let turn = try CheckedTurn(machine: ActionConstrainedCounter.self, in: "ActionConstraintCheckingFixtures.swift")
        let constraints = turn.checked.claims.filter { $0.role == .actionConstraint }
        #expect(constraints.map(\.name.tla) == ["ActionConstraint"])
        #expect(ActionConstrainedCounter.actionConstraintNames == ["ActionConstraint"])
        #expect(turn.exported.checks.actionConstraints.map(\.text) == ["ActionConstraint"])
        #expect(try turn.definition("ActionConstraint") == "count' <= 1")
        #expect(turn.bundle.cfg.contains("ACTION_CONSTRAINT ActionConstraint"))
    }

    @Test("An excluded successor does not become a sampled deadlock")
    func samplingStopsInconclusivelyAtConstraintBoundary() throws {
        let initial = try ActionConstrainedCounter(configuredWith: .init())
        var generator = SystemRandomNumberGenerator()
        let result = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 3,
            checking: .init(properties: [], checkDeadlock: true), using: &generator)
        guard case .inconclusive(let trace, .deadEnd) = result else {
            Issue.record("A transition excluded by ACTION_CONSTRAINT is not a deadlock")
            return
        }
        #expect(trace.map { $0.state.count } == [0, 1])
    }

    @Test("An excluded transition still reports the invariant failure at its complete boundary state")
    func checksExcludedBoundaryState() throws {
        let initial = try ActionConstrainedCounter(configuredWith: .init())
        let selected = ModelChecks<ActionConstrainedCounter.Property>(properties: [.BelowTwo], checkDeadlock: true)
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4, checking: selected)
        let boundary = try #require(graph.safetyViolations.keys.first)
        #expect(boundary.count == 2)
        #expect(graph.safetyViolations[boundary] == [.invariant(.BelowTwo)])
        #expect(graph.transitions[boundary] == nil)
        #expect(try graph.trace(to: boundary).map { $0.state.count } == [0, 1, 2])

        let result = try CheckerRun.run(initialMachines: [initial], maximumStates: 4,
            checking: selected, stopOnViolation: false) { _ in }
        #expect(result.states == 2)
        #expect(result.edges == 1)
        #expect(result.violatedInvariants == [.BelowTwo])
    }

    @Test("A decisive boundary probe preserves its actual admission status and the public transition")
    func reportsDecisiveFirstStepBoundary() throws {
        typealias Machine = FirstStepBoundary
        typealias Run = CheckRequest<Machine>
        let examples: [(excludeAction: Bool, view: String?, admission: NativeCounterexampleAdmission,
                        actionRejections: Int, stateRejections: Int)] = [
            (true, nil, .excludedByActionConstraint, 1, 0),
            (false, "byValue", .excludedByStateConstraint, 0, 1),
            (false, nil, .excludedByStateConstraint, 0, 1)
        ]
        for example in examples {
            let config = FirstStepBoundary.Configuration(excludeAction: example.excludeAction)
            let scenario = Run("boundary", configuration: config, checking: [.AtZero], deadlock: nil, view: example.view)
            let report = try scenario.checkReport(maximumStates: 2)
            let coverage = report.coverage
            #expect(coverage.stopReason == .counterexample)
            #expect(coverage.counterexampleAdmission == example.admission)
            #expect(coverage.propertyResults[.AtZero]?.observed == .violated)
            #expect(coverage.context.traversal?.distinctStates == 1)
            #expect(coverage.context.traversal?.retainedTransitions == 0)
            #expect(coverage.context.traversal?.exclusions.actionCandidates == example.actionRejections)
            #expect(coverage.context.traversal?.exclusions.successorStateCandidates == example.stateRejections)
            guard case .counterexample(let witness) = report.outcome else {
                Issue.record("Expected an invariant finding at the first successor")
                continue
            }
            #expect(witness.admission == example.admission)
            #expect(witness.trace.map(\.state.value) == [0, 1])

            var application = try Machine(configuredWith: config)
            #expect(try application.isEnabled(.advance))
            try application.step(.advance)
            #expect(application.snapshot == witness.trace.last?.state)
        }
    }

    // Without an action constraint the one search admits each successor as it is generated, as TLC does. An earlier
    // successor that exceeds the state limit therefore ends the search before a later branch of the same step is evaluated.
    @Test("An earlier successor over the state limit ends the search before a later branch traps")
    func stateLimitOnAnEarlierSuccessorPrecedesALaterBranchTrap() throws {
        let initial = try MixedOutcomeModel(configuredWith: .init())
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1)
        }
    }

    #if os(macOS) || os(Linux)
    @Test("With room for the earlier successor, the later branch's division by zero stops the process")
    func laterBranchTrapStopsTheProcess() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let start = try ActionConstrainedMixedOutcomeModel(configuredWith: .init())
            guard start.result == 0, start.divisor == 0 else { return }
            try atTrap { try ReachabilityGraph(initialMachines: [start], maximumStates: 100) }
        })
    }

    @Test("An enabled action constraint preserves the earlier state cutoff")
    func constrainedSearchStopsAtTheStateLimit() throws {
        let start = try ActionConstrainedMixedOutcomeModel(configuredWith: .init())
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            _ = try ReachabilityGraph(initialMachines: [start], maximumStates: 1)
        }
    }
    #endif
}
