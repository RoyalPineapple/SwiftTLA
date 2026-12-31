@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct ComposedInputAdmissionTests {
    @Test("A composed process's turns are replay steps and cannot be sent as inputs")
    func processTurns() throws {
        typealias Machine = _CheckedSubject<FinishingVisitSystem>
        var machine = try Machine(configuredWith: .init())
        let error = LinkedDoorError.cannotSend("FinishingVisitSystem")
        let turns: [Machine.Action] = [._inside_visit(.arrive), ._inside_visit(.depart)]
        for (index, action) in turns.enumerated() {
            let before = machine.snapshot
            let checkedSteps = try machine.steps()
            let checked = try #require(checkedSteps.first { $0.action == action })
            #expect(throws: error) { try machine.visitLive(action, inputOnly: true) { _ in true } }
            #expect(throws: error) { try machine.send(action) }
            #expect(machine.snapshot == before)
            #expect(throws: error) { try Machine._systemFormalCall(for: action) }

            try machine.step(action)
            #expect(machine.snapshot == checked.successor.snapshot)
            #expect(try machine._systemModel().visit.visits == index + 1)
        }
        var presses = 0
        try machine.visitLive(.press, inputOnly: true) { step in
            presses += 1
            let successor = try step.successor._systemModel()
            #expect(successor.doorbell.lamp.lit)
            return true
        }
        #expect(presses == 1)
    }

    @Test("An input cannot masquerade as an internal step and queue deliveries remain replayable")
    func mismatchedWrapperAndDelivery() throws {
        typealias Machine = _CheckedSubject<InjectedOneWayOwner>
        var machine = try Machine(configuredWith: .init())
        let error = LinkedDoorError.cannotSend("InjectedOneWayOwner")
        let forged = Machine.Action._inside_self(.refreshForwarded)
        let before = machine.snapshot
        #expect(throws: error) { try Machine._systemFormalCall(for: forged) }
        #expect(throws: error) { try machine.visitLive(forged, inputOnly: true) { _ in true } }
        #expect(throws: error) { try machine.send(forged) }
        #expect(machine.snapshot == before)

        let input = Machine.Action.refreshDirect
        #expect(try Machine._systemFormalCall(for: input).name == "refreshDirect")
        var admitted: Machine?
        try machine.visitLive(input, inputOnly: true) { step in
            try #require(admitted == nil)
            admitted = step.successor
            return true
        }
        let sent = try #require(admitted)
        try machine.step(input)
        #expect(machine.snapshot == sent.snapshot)
        #expect(try machine._systemModel().direct.requested)
        #expect(try !machine._systemModel().forwarded.client.requested)
        #expect(machine.snapshot.queues.map(\.pending.count) == [1])
        var offered = 0
        try machine.visitLive(input, inputOnly: true) { _ in offered += 1; return true }
        #expect(offered == 0)

        let delivery = Machine.Action.deliver_self__send_service
        let pending = machine.snapshot
        let checkedSteps = try machine.steps()
        let checked = try #require(checkedSteps.first { $0.action == delivery })
        #expect(throws: error) { try machine.visitLive(delivery, inputOnly: true) { _ in true } }
        #expect(throws: error) { try machine.send(delivery) }
        #expect(machine.snapshot == pending)
        try machine.step(delivery)
        #expect(machine.snapshot == checked.successor.snapshot)
        #expect(machine.snapshot.queues.map(\.pending.count) == [0])
    }
}
