@testable import SwiftTLA
import Testing

/// `@Outputs(of:)` methods: a model takes every output of a member in a method of its own, with a switch Swift checks.
struct OutputsHandlerTests {
    @Test("An owned member's output reaches the @Outputs method in the run of the input")
    func ownedRun() throws {
        var machine = try HandledDoorbell.Machine.makeMachine()
        _ = try machine.send(.press)
        #expect(try machine._liveState.heard == 1)
        _ = try machine.send(.press)
        #expect(try machine._liveState.heard == 2)
    }

    @Test("A linked member's output waits in flight; the @Outputs method takes it later")
    func linkedLater() throws {
        var machine = try HandledLinkedDoorbell.Machine.makeMachine()
        var committed = 0
        try MachineRun.run(&machine, input: .press, committed: &committed,
                           holding: HandledLinkedDoorbell.Machine._liveInFlightInsideSteps) { _, _ in }
        #expect(try machine._liveState.chimes == 0)
        _ = try machine.send(.press)
        #expect(try machine._liveState.chimes == 2)
    }

    @Test("The check of an owned member's outputs: five states")
    func ownedCheck() throws {
        let report = try HandledDoorbell.Machine.ValidationScenario.run("owned",
            checking: Set(HandledDoorbell.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // rings, waiting, heard: (0,0,0) (1,1,0) (1,0,1) (2,1,1) (2,0,2). The check takes an input at every state.
        #expect(graph.transitions.count == 5, "\(report)")
        print("OWNED", HandledDoorbell.Machine.Property.allCases)
    }

    @Test("The check of a linked member's outputs: the method's step is a step of its own, nine states")
    func linkedCheck() throws {
        let report = try HandledLinkedDoorbell.Machine.ValidationScenario.run("linked",
            checking: Set(HandledLinkedDoorbell.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // rings r, rings waiting for the chime q1, chimes waiting for the doorbell q2 (capacity 1): heard = r - q1 and
        // the doorbell's count = heard - q2, so (r, q1, q2) names a state. r = 0: 1; r = 1: q1 = 1, or q1 = 0 with q2 0
        // or 1: 3; r = 2: q1 = 2, or q1 = 1 or 0 with q2 0 or 1: 5. Nine states.
        #expect(graph.transitions.count == 9, "\(report)")
    }
}
