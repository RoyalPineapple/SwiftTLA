@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct ComposedInputAdmissionTests {
    @Test("A composed process's turns are replay steps and cannot be sent as inputs")
    func processTurns() throws {
        typealias Machine = FinishingVisitSystem.Machine
        var machine = try Machine.makeMachine()
        let error = LinkedDoorError.cannotSend("FinishingVisitSystem")
        let turns: [Machine.Action] = [._inside_visit(.arrive), ._inside_visit(.depart)]
        for (index, action) in turns.enumerated() {
            let before = machine.snapshot
            var context = CheckingContext(registers: Machine.CheckingRegisters())
            let checkedSteps = try machine.steps(checking: &context)
            let checked = try #require(checkedSteps.first { $0.action == action })
            #expect(throws: error) { try machine._liveInputOutcomes(action) }
            #expect(throws: error) { try machine._liveInputWaitsForQuiet(action) }
            #expect(throws: error) { try machine.send(action) }
            #expect(machine.snapshot == before)
            #expect(throws: error) { try Machine._systemFormalCall(for: action) }

            try machine.step(action)
            #expect(machine.snapshot == checked.machine.snapshot)
            #expect(try machine._systemModel().visit.visits == index + 1)
        }
        let inputOutcomes = try machine._liveInputOutcomes(.press)
        let input = try #require(inputOutcomes.first)
        #expect(try input.machine._systemModel().doorbell.lamp.lit)
    }

    @Test("A passthrough wrapper accepts only its own authored input and queue deliveries remain replayable")
    func mismatchedWrapperAndDelivery() throws {
        typealias Machine = InjectedOneWayOwner.Machine
        var machine = try Machine.makeMachine()
        let error = LinkedDoorError.cannotSend("InjectedOneWayOwner")
        let forged = Machine.Action._input_refreshDirect(.refreshForwarded)
        let before = machine.snapshot
        #expect(throws: error) { try Machine._systemFormalCall(for: forged) }
        #expect(throws: error) { try machine._liveInputOutcomes(forged) }
        #expect(throws: error) { try machine.send(forged) }
        #expect(machine.snapshot == before)

        let input = Machine.Action.refreshDirect
        #expect(try Machine._systemFormalCall(for: input).name == "refreshDirect")
        let sentOutcomes = try machine._liveInputOutcomes(input)
        let sent = try #require(sentOutcomes.first)
        try machine.step(input)
        #expect(machine.snapshot == sent.machine.snapshot)
        #expect(try machine._systemModel().direct.requested)
        #expect(try !machine._systemModel().forwarded.client.requested)
        #expect(machine.snapshot.queues.map(\.count) == [1])
        #expect(try machine._liveInputOutcomes(input).isEmpty)

        let delivery = Machine.Action.deliver_self__send_service
        let pending = machine.snapshot
        var context = CheckingContext(registers: Machine.CheckingRegisters())
        let checkedSteps = try machine.steps(checking: &context)
        let checked = try #require(checkedSteps.first { $0.action == delivery })
        #expect(throws: error) { try machine._liveInputOutcomes(delivery) }
        #expect(throws: error) { try machine.send(delivery) }
        #expect(machine.snapshot == pending)
        try machine.step(delivery)
        #expect(machine.snapshot == checked.machine.snapshot)
        #expect(machine.snapshot.queues.map(\.count) == [0])
    }
}
