import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of breadth-first exploration control keeps its invariants in every reachable state.
struct ExplorationControlModelTests {
    @Test("Every reachable control state keeps the model's invariants", arguments: [1, 2, 3, 5])
    func everyReachableControlStateKeepsTheInvariants(budget: Int) throws {
        let machine = try ExplorationControl.Machine.makeMachine(configuration: .init(budget: budget))
        let report = try machine.checkReport(
            properties: Set(ExplorationControl.Machine.Property.allCases), checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
        // Every way a run ends is reachable: the model is not vacuous.
        let outcomes = Set(graph.transitions.keys.map(\.state.outcome))
        #expect(outcomes == Set(ExplorationControl.Outcome.allCases))
        print("ExplorationControl: budget \(budget), \(graph.transitions.count) states")
    }

    @Test("termination rejects a stalled expansion even when deadlock checking is disabled")
    func rejectsStalledExpansion() throws {
        let configuration = ExplorationControl.Configuration(budget: 2)
        let initial = try ExplorationControl.Machine.makeMachine(configuration: configuration)
        var state = initial.state
        state.phase = .expanding
        state.discovered = 1
        state.layerEnd = 1
        state.head = 2
        state.failureRecorded = true
        let stalled = ExplorationControl.Machine._machineForRefinement(state, configuration: configuration)
        let graph = try ReachabilityGraph(initialMachines: [stalled], maximumStates: 8,
            checking: .init(properties: [.terminates], checkDeadlock: false))
        #expect(graph.temporalResults[.terminates]?.status == .violated)
    }


    @Test("The control claims reject a premature state-limit result and a source outside its active layer")
    func rejectsFalseBudgetAndLayerEvidence() throws {
        let configuration = ExplorationControl.Configuration(budget: 2)
        var machine = try ExplorationControl.Machine.makeMachine(configuration: configuration)
        try machine.step(.admitInitial)
        var premature = machine.state
        premature.phase = .done
        premature.outcome = .stateLimit
        let budget = ExplorationControl.Machine._machineForRefinement(premature, configuration: configuration)
        #expect(try budget.violatedInvariants(checking: [.stateLimitRequiresFullBudget], atLevel: 1) == [.stateLimitRequiresFullBudget])

        try machine.step(.finishAdmission)
        try machine.step(.startLayer)
        try machine.step(.takeSource)
        var wrongSource = machine.state
        wrongSource.layerStart = wrongSource.head
        let layer = ExplorationControl.Machine._machineForRefinement(wrongSource, configuration: configuration)
        #expect(try layer.violatedInvariants(checking: [.visitingOnlyWhileExpanding], atLevel: 1) == [.visitingOnlyWhileExpanding])
    }

    @Test("Spilling starts once, from the states found so far, and a start past them breaks the claim")
    func spillingStartsOnceAtADiscovery() throws {
        let configuration = ExplorationControl.Configuration(budget: 2)
        var machine = try ExplorationControl.Machine.makeMachine(configuration: configuration)
        try machine.step(.admitInitial)
        try machine.step(.startSpilling)
        #expect(machine.state.spilling && machine.state.spillFrom == 1)
        #expect(throws: (any Error).self) { try machine.step(.startSpilling) }

        var early = machine.state
        early.spillFrom = 2
        let forged = ExplorationControl.Machine._machineForRefinement(early, configuration: configuration)
        #expect(try forged.violatedInvariants(checking: [.spillingStartsAtADiscovery], atLevel: 1) == [.spillingStartsAtADiscovery])
    }

}
