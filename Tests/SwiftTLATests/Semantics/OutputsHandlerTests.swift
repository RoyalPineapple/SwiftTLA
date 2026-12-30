@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// `@Outputs(of:)` methods: a model takes every output of a member in a method of its own, with a switch Swift checks.
struct OutputsHandlerTests {
    @Test("An owned member's output reaches the @Outputs method inside the step that makes it")
    func ownedRun() throws {
        var machine = try _CheckedSubject<HandledDoorbell>(configuredWith: .init())
        _ = try machine.send(.press)
        #expect(try machine._liveState.heard == 1)
        _ = try machine.send(.press)
        #expect(try machine._liveState.heard == 2)
    }

    @Test("An owned member's @Outputs method runs right after the call returns, before the caller's next line")
    func ownedRunsAfterTheCall() throws {
        var machine = try _CheckedSubject<ReadingDoorbell>(configuredWith: .init())
        _ = try machine.send(.press)
        #expect(try machine._liveState.heardWhenPressed == 1)
        let report = try CheckRequest<_CheckedSubject<ReadingDoorbell>>("reading",
            checking: Set(_CheckedSubject<ReadingDoorbell>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the action must see its own ring:\n\(report)")
            return
        }
    }

    @Test("A terminating owned request and answer commit together without escaping outputs")
    func ownedRequestAndAnswerKept() throws {
        var machine = try _CheckedSubject<Pairing>(configuredWith: .init())
        let outputs = try machine.send(.tapPair)
        #expect(outputs.isEmpty)
        let model = try machine._systemModel()
        #expect(model.phone.state == .paired)
        #expect(model.device.state == .bound)
    }

    @Test("A linked member's output waits in flight; the @Outputs method takes it later")
    func linkedLater() throws {
        typealias Machine = _CheckedSubject<HandledLinkedDoorbell>
        var order = _TurnOrder()
        try order.execution.begin(inDomain: true)
        let run = MachineRun<Machine>()
        var machine = try run.input(.press, to: Machine(configuredWith: .init())).machine
        try order.execution.commitInput()
        let waiting = try run.take(machine, schedule: &order, actorAdmission: true)
        #expect(waiting == nil && order.execution.committed == 0)
        #expect(try machine._liveState.chimes == 0)
        var schedule = _TurnOrder()
        try MachineRun.run(&machine, input: nil, schedule: &schedule) { _, _ in }
        #expect(schedule.execution.committed == 2)
        #expect(try machine._liveState.chimes == 1)
    }

    @Test("The check of an owned member's outputs: three states")
    func ownedCheck() throws {
        let report = try CheckRequest<_CheckedSubject<HandledDoorbell>>("owned",
            checking: Set(_CheckedSubject<HandledDoorbell>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        // rings, heard: the ring is heard inside the press, so heard = rings: (0,0) (1,1) (2,2).
        #expect(graph.transitions.count == 3, "\(report)")
    }

    @Test("The check of a linked member's outputs: the method's step is a step of its own, eight states")
    func linkedCheck() throws {
        let report = try CheckRequest<_CheckedSubject<HandledLinkedDoorbell>>("linked",
            checking: Set(_CheckedSubject<HandledLinkedDoorbell>.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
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
        var machine = try _CheckedSubject<HandledLinkedDoorbell>(configuredWith: .init())
        try machine.step(.press)
        #expect(try machine._liveState.$chime.member.heard == 0)
        try machine.step(.deliver_self__send_chime)
        #expect(try machine._liveState.$chime.member.heard == 1)
        #expect(try machine._liveState.chimes == 0)
        try machine.step(.deliver_chime_outputs)
        #expect(try machine._liveState.chimes == 1)
        _ = try machine.send(.press)
        #expect(try machine._liveState.$chime.member.heard == 2)
        #expect(try machine._liveState.chimes == 2)
    }
}

extension OutputsHandlerTests {
    @Test("Each attempted press owns its nested sends and publishes in handler order only on success")
    func orderedAttempt() throws {
        let start = OrderChainPanel()
        var attempts: [Int] = []
        var batches: [[TLAValue]] = []
        var rejected: [Int] = []
        var published: [Int] = []
        try _forEachAuthoredSuccessor(of: start, events: { event in
            guard case .capacityRejected(let sender) = event else { Issue.record("Unexpected event"); return }
            let arm = try #require(attempts.last)
            #expect(sender?.recorded() == RecordedChoice(taken: [arm - 1], sizes: [5], values: [.int(arm)]))
            rejected.append(arm)
        }, { panel, choices, assertions in
            let arm = try _oneOf([1, 2, 3, 4, 5], choices: choices)
            attempts.append(arm)
            try panel.press(_swiftTLAChoices: choices, _swiftTLAAssertions: assertions)
            if arm == 2 { throw Refusal(reason: "discard all three sends") }
            if arm == 3 { throw Refusal.outboxFull(1) }
            if arm == 4 { _failOwnedOutputs(Refusal.outboxFull(1), in: &panel._swiftTLARequests) }
        }, said: { _ in [] }, requests: { panel, requests, choices, handlers in
            let arm = try #require(attempts.last)
            #expect(choices.recorded() == RecordedChoice(taken: [arm - 1], sizes: [5], values: [.int(arm)]))
            let taken = try #require(handlers)
            #expect(taken.map(\.sender) == ["bell", "chime"])
            #expect(taken.map(\.method) == ["bellSaid", "chimeSaid"])
            published.append(arm)
            #expect(panel._swiftTLARequests == nil)
            #expect(panel.bell.rings == 1 && panel.chime.heard == 1)
            #expect(requests.allSatisfy { $0.owner.isEmpty && $0.output.baseName == "_send_recorder" })
            batches.append(try requests.map { try $0.output.arguments[1].formalValue })
        })
        #expect(attempts == [1, 2, 3, 4, 5])
        #expect(rejected == [3, 4])
        #expect(published == [1, 5])
        #expect(batches == [[.int(1), .int(3), .int(2)], [.int(1), .int(3), .int(2)]])
        #expect(start.bell.rings == 0 && start.chime.heard == 0 && start._swiftTLARequests == nil)
    }

    @Test("Live machines and steps publish neither a trace nor a pending sender batch")
    func liveExecution() async throws {
        typealias Machine = _CheckedSubject<HandledLinkedDoorbell>
        let source = try Machine(configuredWith: .init())
        var live: [MachineStepKey<Machine>] = []
        try source.visitLive(.press, inputOnly: true, resuming: .init(picking: nil)) { step in
            #expect(step.receipt == nil)
            live.append(MachineStepKey(step))
            return true
        }
        try #require(live.count == 1)
        var checked: [MachineStepKey<Machine>] = []
        try source.visitOutcomes(for: .press) { event in
            if case .step(let step) = event {
                let receipt = try #require(step.receipt)
                try #require(receipt.taken.count == 1)
                let handler = receipt.taken[0]
                #expect(handler.owner.isEmpty && handler.sender == "bell")
                #expect(handler.method == "bellSaid")
                #expect(try handler.output.value(as: LinkedBell.Output.self) == .ring)
                try #require(receipt.posts.count == 1)
                let post = try receipt.posts[0].message()
                #expect(post.sender == "self" && post.receiver == "chime" && post.effect == "hear")
                checked.append(MachineStepKey(step))
                #expect(step.successor.snapshot.queues.map(\.pending.count) == [0, 1])
            }
            return true
        }
        #expect(checked == live)

        var machine = try Machine(configuredWith: .init())
        _ = try machine.send(.press)
        #expect(try machine._liveState.chimes == 1)
        #expect(try machine._liveState._swiftTLARequests == nil)

        let actor = try await Machine.Actor()
        try await actor.send(.press)
        try await actor.settle()
        let settled = try await actor.model
        #expect(settled.chimes == 1)
        #expect(settled._swiftTLARequests == nil)
    }
}
