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

    @Test("The check of a linked member's outputs: the method's step is a step of its own, twelve states")
    func linkedCheck() throws {
        let report = try HandledLinkedDoorbell.Machine.ValidationScenario.run("linked",
            checking: Set(HandledLinkedDoorbell.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // As LinkedDoorbell's check: the doorbell's count is heard minus the chime outputs waiting, so it adds no state.
        // rings r, rings waiting for the doorbell's bell method b, rings at the chime's door d, heard h, chime outputs
        // waiting c; each queue holds one, and a full queue holds back the step that fills it. r = b + d + h, so
        // (r, b, d, h, c) names a state, with c = 0 unless h > 0. r = 0: 1. r = 1: b, d, or h = 1 with c 0 or 1: 4.
        // r = 2: b and d, h = 2 with c 0 or 1, or h = 1 beside b or d with c 0 or 1: 7. Twelve states.
        #expect(graph.transitions.count == 12, "\(report)")
    }
}

extension OutputsHandlerTests {
    @Test("A message sent through a linked member's door waits; the member takes it later, and its output comes back later")
    func doorSends() throws {
        var machine = try HandledLinkedDoorbell.Machine.makeMachine()
        var committed = 0
        try MachineRun.run(&machine, input: .press, committed: &committed,
                           holding: HandledLinkedDoorbell.Machine._liveInFlightInsideSteps) { _, _ in }
        #expect(look(try machine._liveState.$chime.heard) == 0)
        _ = try machine.send(.press)
        #expect(look(try machine._liveState.$chime.heard) == 2)
        #expect(try machine._liveState.chimes == 2)
    }
}
