@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// `@Outputs(of:)` methods: a model takes every output of a member in a method of its own, with a switch Swift checks.
struct OutputsHandlerTests {
    @Test("An owned member's output reaches the @Outputs method inside the step that makes it")
    func ownedRun() throws {
        var machine = try HandledDoorbell.Interleaving.makeMachine()
        _ = try machine.send(.press)
        #expect(try machine._liveState.heard == 1)
        _ = try machine.send(.press)
        #expect(try machine._liveState.heard == 2)
    }

    @Test("An owned member's @Outputs method runs right after the call returns, before the caller's next line")
    func ownedRunsAfterTheCall() throws {
        var machine = try ReadingDoorbell.Interleaving.makeMachine()
        _ = try machine.send(.press)
        #expect(try machine._liveState.heardWhenPressed == 1)
        let report = try CheckRequest<ReadingDoorbell.Interleaving>("reading",
            checking: Set(ReadingDoorbell.Interleaving.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the action must see its own ring:\n\(report)")
            return
        }
    }

    @Test("A terminating owned request and answer commit together without escaping outputs")
    func ownedRequestAndAnswerKept() throws {
        var machine = try Pairing.Interleaving.makeMachine()
        let outputs = try machine.send(.tapPair)
        #expect(outputs.isEmpty)
        let model = try machine._systemModel()
        #expect(model.phone.state == .paired)
        #expect(model.device.state == .bound)
    }

    @Test("A linked member's output waits in flight; the @Outputs method takes it later")
    func linkedLater() throws {
        var machine = try HandledLinkedDoorbell.Interleaving.makeMachine()
        var committed = 0
        try MachineRun.run(&machine, input: .press, committed: &committed,
                           holding: Set(HandledLinkedDoorbell.Interleaving._liveLinkedRunners.joined())) { _, _ in }
        #expect(try machine._liveState.chimes == 0)
        // The door holds one message, so a second press waits for the chime: a run without the hold takes it.
        try MachineRun.run(&machine, input: nil, committed: &committed) { _, _ in }
        #expect(try machine._liveState.chimes == 1)
    }

    @Test("The check of an owned member's outputs: three states")
    func ownedCheck() throws {
        let report = try CheckRequest<HandledDoorbell.Interleaving>("owned",
            checking: Set(HandledDoorbell.Interleaving.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // rings, heard: the ring is heard inside the press, so heard = rings: (0,0) (1,1) (2,2).
        #expect(graph.transitions.count == 3, "\(report)")
    }

    @Test("The check of a linked member's outputs: the method's step is a step of its own, eight states")
    func linkedCheck() throws {
        let report = try CheckRequest<HandledLinkedDoorbell.Interleaving>("linked",
            checking: Set(HandledLinkedDoorbell.Interleaving.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // As LinkedDoorbell's check (LinkedMemberTests): eight states. The doorbell's count is heard minus the chime
        // outputs waiting, so it adds no state.
        #expect(graph.transitions.count == 8, "\(report)")
    }
}

extension OutputsHandlerTests {
    @Test("A message sent through a linked member's door waits; the member takes it later, and its output comes back later")
    func doorSends() throws {
        var machine = try HandledLinkedDoorbell.Interleaving.makeMachine()
        var committed = 0
        try MachineRun.run(&machine, input: .press, committed: &committed,
                           holding: Set(HandledLinkedDoorbell.Interleaving._liveLinkedRunners.joined())) { _, _ in }
        #expect(try machine._liveState.$chime.member.heard == 0)
        try MachineRun.run(&machine, input: nil, committed: &committed) { _, _ in }
        #expect(try machine._liveState.$chime.member.heard == 1)
        #expect(try machine._liveState.chimes == 1)
        _ = try machine.send(.press)
        #expect(try machine._liveState.$chime.member.heard == 2)
        #expect(try machine._liveState.chimes == 2)
    }
}

extension OutputsHandlerTests {
    @Test("Live machines and steps have no trace storage and leave the checker log untouched")
    func liveExecution() async throws {
        typealias Machine = HandledLinkedDoorbell.Interleaving
        #expect(MemoryLayout<Machine>.size == MemoryLayout<SystemSnapshot>.size)
        // The holder and directed reply travel beside the member writes and sends.
        // Branch choices and handler receipts belong to the occurrence.
        typealias Changes = (NetworkOwner?, TransitionEffectObservation?, [SystemBoxState], [SystemBoxRequest])
        #expect(MemoryLayout<SystemBoxStep>.size == MemoryLayout<Changes>.size)

        let observer = _AuthoredEffectLog()
        try await _AuthoredEffectLog.$current.withValue(observer) {
            #expect(_TakenOutputs.active == nil)
            var machine = try Machine.makeMachine()
            _ = try machine.send(.press)
            #expect(try machine._liveState.chimes == 1)

            let actor = try await Machine.Actor()
            try await actor.send(.press)
            try await actor.settle()
            #expect(try await actor.model.chimes == 1)
        }
        #expect(observer.count == 0)
        #expect(_TakenOutputs.active == nil)
    }
}
