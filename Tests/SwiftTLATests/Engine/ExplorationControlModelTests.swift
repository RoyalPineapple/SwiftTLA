@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of breadth-first exploration control keeps its invariants in every reachable state.
struct ExplorationControlModelTests {
    private typealias Control = SwiftTLAEngineModels.ExplorationControl
    private typealias Driver = ExplorationControlSelfCheck.Machine

    @Test("Every reachable control state keeps the model's invariants", arguments: [1, 2, 3, 5])
    func everyReachableControlStateKeepsTheInvariants(budget: Int) throws {
        let machine = try Driver.makeMachine(configuration: .init(budget: budget))
        let report = try machine.checkReport(
            properties: Set(Driver.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.temporalResults[.control(.terminates)]?.status == .satisfied)
        // Every way a run ends is reachable: the model is not vacuous.
        let states = try graph.transitions.keys.map { snapshot in
            try #require(snapshot.owned?.value as? ExplorationControlSelfCheck).control
        }
        #expect(Set(states.map(\.outcome)) == Set(SwiftTLAEngineModels.ExplorationOutcome.allCases))
        #expect(states.contains { $0.violationHeld && $0.visiting } == (budget > 1))
        #expect(states.contains { $0.violationHeld && $0.outcome == .violation } == (budget > 1))
        print("ExplorationControl: budget \(budget), \(graph.transitions.count) states")
    }

    @Test("An initial evaluation failure cannot be discarded by reporting no starts")
    func rejectsMissingStartsAfterFailure() throws {
        let configuration = Control.Configuration(budget: 1)
        var machine = try Control.Machine.makeMachine(configuration: configuration)
        try machine.step(.recordEvaluationFailure)
        // The member accepts holder calls unconditionally. Its invariant catches the invalid call.
        try machine.step(.noInitialStates)
        #expect(try machine.violatedInvariants(atLevel: 1) == [.initialAbsenceHasNoAdmissions])
    }

    @Test("termination rejects a stalled expansion even when deadlock checking is disabled")
    func rejectsStalledExpansion() throws {
        let configuration = Control.Configuration(budget: 2)
        let initial = try Control.Machine.makeMachine(configuration: configuration)
        var state = initial.state
        state.phase = .expanding
        state.discovered = 1
        state.layerEnd = 1
        state.head = 2
        state.failureRecorded = true
        // The driver has no legal observation at this corrupt source. The member's termination claim must catch it.
        let stalled = Control.Machine._machineForRefinement(state, configuration: configuration)
        let holder = try ExplorationControlSelfCheck(budget: configuration.budget, control: stalled._systemModel())
        let driver = try Driver._ownedProjection(holder)
        #expect(try driver._systemModelForStep().control.head == 2)
        let graph = try ReachabilityGraph(initialMachines: [driver], maximumStates: 8,
            checking: .init(properties: [.control(.terminates)], checkDeadlock: false))
        #expect(graph.temporalResults[.control(.terminates)]?.status == .violated)
    }

    @Test("The control claims reject a premature state-limit result and a source outside its active layer")
    func rejectsFalseBudgetAndLayerEvidence() throws {
        let configuration = Control.Configuration(budget: 2)
        var machine = try Control.Machine.makeMachine(configuration: configuration)
        try machine.step(.admitInitial)
        var premature = machine.state
        premature.phase = .done
        premature.outcome = .stateLimit
        let budget = Control.Machine._machineForRefinement(premature, configuration: configuration)
        #expect(try budget.violatedInvariants(checking: [.stateLimitRequiresFullBudget], atLevel: 1) == [.stateLimitRequiresFullBudget])

        try machine.step(.finishAdmission)
        try machine.step(.startLayer)
        try machine.step(.takeSource)
        var wrongSource = machine.state
        wrongSource.layerStart = wrongSource.head
        let layer = Control.Machine._machineForRefinement(wrongSource, configuration: configuration)
        #expect(try layer.violatedInvariants(checking: [.visitingOnlyWhileExpanding], atLevel: 1) == [.visitingOnlyWhileExpanding])
    }

}
