@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of breadth-first exploration control keeps its invariants in every reachable state.
struct ExplorationControlModelTests {
    private typealias Control = SwiftTLAEngineModels.ExplorationControl
    private typealias Driver = ExplorationControlSelfCheck.Interleaving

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

    @Test("A failed initial evaluation is terminal and can never become an empty start set")
    func rejectsMissingStartsAfterFailure() throws {
        var driver = try Driver.makeMachine(configuration: .init(budget: 1))
        _ = try driver.send(.evaluationFailed)
        let snapshot = driver.snapshot
        #expect(try driver._systemModelForStep().control.outcome == .evaluationFailure)
        #expect(throws: GeneratedMachineError.self) { _ = try driver.send(.noInitialStates) }
        #expect(throws: GeneratedMachineError.self) { _ = try driver.send(.admitInitial) }
        #expect(driver.snapshot == snapshot)
    }

    @Test("An evaluation failure cannot leave a probe or source active")
    func rejectsOpenFault() throws {
        let configuration = Control.Configuration(budget: 1)
        let machine = try _CheckedSubject<Control>.makeMachine(configuration: configuration)
        let changed = machine.replacing(outcome: .evaluationFailure)
        #expect(try changed.violatedInvariants(checking: [.failureClosesTheSearch], atLevel: 1) == [.failureClosesTheSearch])
    }

    @Test("termination rejects a stalled expansion even when deadlock checking is disabled")
    func rejectsStalledExpansion() throws {
        let configuration = Control.Configuration(budget: 2)
        let initial = try _CheckedSubject<Control>.makeMachine(configuration: configuration)
        // The driver has no legal observation at this corrupt source. The member's termination claim must catch it.
        let stalled = initial.replacing(phase: .expanding, discovered: 1, head: 2, layerEnd: 1)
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
        var machine = try _CheckedSubject<Control>.makeMachine(configuration: configuration)
        try machine.step(.admitInitial)
        let budget = machine.replacing(phase: .done, outcome: .stateLimit)
        #expect(try budget.violatedInvariants(checking: [.stateLimitRequiresFullBudget], atLevel: 1) == [.stateLimitRequiresFullBudget])

        try machine.step(.finishAdmission)
        try machine.step(.startLayer)
        try machine.step(.takeSource)
        let layer = machine.replacing(layerStart: machine.head)
        #expect(try layer.violatedInvariants(checking: [.visitingOnlyWhileExpanding], atLevel: 1) == [.visitingOnlyWhileExpanding])
    }

}

private extension SwiftTLAEngineModels.ExplorationControl {
    func replacing(phase phaseValue: Phase? = nil, outcome outcomeValue: ExplorationOutcome? = nil,
        discovered discoveredValue: Int? = nil, head headValue: Int? = nil,
        layerStart layerStartValue: Int? = nil, layerEnd layerEndValue: Int? = nil) -> Self {
        Self(budget: budget, phase: phaseValue ?? phase, outcome: outcomeValue ?? outcome,
            discovered: discoveredValue ?? discovered, head: headValue ?? head,
            layerStart: layerStartValue ?? layerStart, layerEnd: layerEndValue ?? layerEnd, level: level,
            visiting: visiting, violationHeld: violationHeld)
    }
}
