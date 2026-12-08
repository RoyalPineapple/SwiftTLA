@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

struct GeneratedAlgorithmMachineTests {
    @Test("generated actions retain collision-safe Swift cases")
    func sanitizesGeneratedActions() throws {
        let dotted = SanitizedActionModel.Action.procedure_work_enter
        let underscored = SanitizedActionModel.Action.procedure_work_enter_2
        let dashed = SanitizedActionModel.Action.step_2
        #expect((dotted == underscored) == false)
        #expect((underscored == dashed) == false)
        let machine = try SanitizedActionModel.Machine.makeMachine()
        #expect(try machine.formalCall(for: dotted).name == "procedure_work_enter")
        #expect(try machine.formalCall(for: underscored).name == "procedure_work_enter__2")
        #expect(try machine.formalCall(for: dashed).name == "step_2")
        #expect((dashed == dotted) == false)
    }

    @Test("A source action named Terminating remains executable")
    func terminationNameDoesNotHideAction() throws {
        var machine = try SanitizedActionModel.Machine.makeMachine()
        #expect(try machine.enabledActions().contains(.Terminating))
        let call = try machine.formalCall(for: .Terminating)
        #expect(call.name == "Terminating")
        try machine.send(.Terminating)
        #expect(machine.state.value == 4)
    }

    @Test("generated actions accept a case named toInvocation")
    func permitsCurrentActionNames() {
        #expect(InvocationNamedActionModel.Action.toInvocation == .toInvocation)
    }

    @Test("a bounded Algorithm generates the ordinary typed state machine")
    func generatedAlgorithmUsesTheSharedLowering() throws {
        var machine = try GeneratedAlgorithmCounter.Machine.makeMachine()
        #expect(machine.state.count == 0)
        let action = GeneratedAlgorithmCounter.Action.increment(process: .left)
        let transitionBefore = machine.state
        try machine.send(action)
        #expect(transitionBefore.count == 0)
        #expect(machine.state.count == 1)
    }

    @Test("a generated machine accepts one declared initial state")
    func generatedMachineAcceptsDeclaredInitialState() throws {
        var machine = try SeededCounterMachine.Machine.makeMachine(.init(value: 2))

        #expect(machine.state.value == 2)
        try machine.send(.advance)
        #expect(machine.state.value == 0)
    }

    @Test("a generated machine rejects an initial state outside Init")
    func generatedMachineRejectsUndeclaredInitialState() {
        do {
            _ = try SeededCounterMachine.Machine.makeMachine(.init(value: 3))
            Issue.record("Expected an invalid initial state error")
        } catch GeneratedMachineError.invalidInitialState {
        } catch {
            Issue.record("Expected an invalid initial state error, got \(error)")
        }
    }

    @Test("a generated machine does not select an arbitrary initial state")
    func generatedMachineRequiresAnInitialStateWhenInitIsPlural() {
        do {
            _ = try SeededCounterMachine.Machine.makeMachine()
            Issue.record("Expected an ambiguous initial state error")
        } catch GeneratedMachineError.ambiguousInitialState {
        } catch {
            Issue.record("Expected an ambiguous initial state error, got \(error)")
        }
    }
}
