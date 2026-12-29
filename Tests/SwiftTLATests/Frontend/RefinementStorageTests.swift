@testable import CheckFixtures
import Testing
@testable import SwiftTLA

@Suite struct RefinementStorageTests {
    @Test func aSingleRepeatingStepNeedsNoCarriedPosition() throws {
        var machine = try LoopingSwitch.Machine.makeMachine()
        let start = machine.snapshot
        try machine.step(.flip)
        #expect(machine.state.on)
        try machine.step(.flip)
        #expect(machine.snapshot == start)
    }

    @Test func aSavedValueAndItsContinuationSurviveTheMapping() throws {
        let graph = try ReachabilityGraph(initialMachines: ReadingSource.Machine.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 3)
        guard case .satisfied = graph.refinementVerdict(for: .simpler) else {
            Issue.record("The mapped process must satisfy the target's start and steps.")
            return
        }
        #expect(ReadingSource.Machine.refinementProperties == [.simpler])
    }

    @Test func aPendingOutputSurvivesTheMapping() throws {
        let graph = try ReachabilityGraph(initialMachines: LightSource.Machine.initialMachines(), maximumStates: 3)
        #expect(graph.transitions.count == 2)
        guard case .satisfied = graph.refinementVerdict(for: .simple) else {
            Issue.record("The mapped state must preserve the pending output.")
            return
        }
        #expect(LightSource.Machine.refinementProperties == [.simple])
    }

    @Test func aDifferentProcessLayoutUsesTheDeclaredStepLabels() throws {
        let mapped = WaitingSource(value: 1, labels: TotalMap([1: "end", 2: "start"])).simpler
        #expect(mapped.position[1] == .leave)
        #expect(mapped.position[2] == .enter)
        let graph = try ReachabilityGraph(initialMachines: WaitingSource.Machine.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 4)
        guard case .satisfied = graph.refinementVerdict(for: .simpler) else {
            Issue.record("The mapped process must satisfy the target's start and steps.")
            return
        }
        #expect(WaitingSource.Machine.refinementProperties == [.simpler])
    }

    @Test func aFinishedFamilyMemberStaysFinished() throws {
        let target = try FinishingTarget.Machine._machineForRefinement(.init(count: 2), position: [1: .finished, 2: .finished])
        #expect(!target._hasUnfinishedProcess)
        let active = try FinishingTarget.Machine._machineForRefinement(.init(count: 1), position: [1: .finish, 2: .finished])
        #expect(active._hasUnfinishedProcess)
    }

    @Test func theLastStepAndItsReturnHaveDifferentLabels() throws {
        #expect(FinalLabelTarget.Position.finish.rawValue == "finished")
        #expect(FinalLabelTarget.Position.finished.rawValue == "Done")
        let active = try FinalLabelTarget.Machine._machineForRefinement(.init(count: 1), position: [1: .finish, 2: .finished])
        #expect(active._hasUnfinishedProcess)
        let done = try FinalLabelTarget.Machine._machineForRefinement(.init(count: 2), position: [1: .finished, 2: .finished])
        #expect(!done._hasUnfinishedProcess)
    }

    @Test func aProcedureReturnsToTheSameStepInTheTarget() throws {
        let graph = try ReachabilityGraph(initialMachines: CopySource.Machine.initialMachines(), maximumStates: 10)
        #expect(graph.transitions.keys.contains { $0.state.value == 8 })
        guard case .satisfied = graph.refinementVerdict(for: .simpler) else {
            Issue.record("The mapping must preserve the procedure argument and return address.")
            return
        }
    }

    @Test func aFamilyAlsoAcceptsTheOrdinaryInitializerForAnIdentityMapping() throws {
        let graph = try ReachabilityGraph(initialMachines: FinishingPeer.Machine.initialMachines(), maximumStates: 5)
        #expect(graph.transitions.count == 4)
        guard case .satisfied = graph.refinementVerdict(for: .simpler) else {
            Issue.record("The mapping must preserve each family member's waiting position.")
            return
        }
    }
}
