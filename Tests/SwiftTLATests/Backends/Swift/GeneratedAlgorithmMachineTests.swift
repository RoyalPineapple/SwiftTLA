@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLACompiler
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
        try machine.step(.Terminating)
        #expect(machine.state.value == 4)
    }

    @Test("the compiler-owned terminal case is a real case and the finished process's control edge")
    func suppliesImplicitTerminalAction() throws {
        typealias Counter = ImplicitTerminationCounter
        func label(_ action: Counter.Action) -> String {
            switch action {
            case .advance: return "advance"
            case .Terminating: return "Terminating"
            }
        }
        #expect(Counter.Action.allCases.map(label) == ["advance", "Terminating"])
        #expect(Counter.Action(rawValue: "Terminating") == .Terminating)

        var machine = try Counter.Machine.makeMachine()
        let scopes = try machine.fairnessConditions()
        #expect(scopes.map(\.name) == ["Next", "advance"])
        let whole = try #require(scopes.first { $0.name == "Next" })
        let process = try #require(scopes.first { $0.name == "advance" })
        #expect(!whole.isStrong && !process.isStrong)
        #expect(whole.matches(.advance) && whole.matches(.Terminating))
        #expect(process.matches(.advance) && !process.matches(.Terminating))
        var run = machine
        let start = machine.snapshot
        #expect(try machine.enabledActions() == [.advance])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process has not finished")) { try machine.step(.Terminating) }
        #expect(machine.snapshot == start)

        try machine.step(.advance)
        let done = machine.snapshot
        #expect(machine.state.value == 1)
        #expect(try machine.enabledActions() == [.Terminating])
        let edges = try machine.successors()
        #expect(edges.map(\.action).map(label) == ["Terminating"])
        #expect(edges.map(\.machine.snapshot) == [done])
        #expect(try machine.formalCall(for: .Terminating) == FormalActionCall(name: "Terminating", arguments: []))
        #expect(try machine.successor(for: .Terminating, matching: done)?.snapshot == done)
        try machine.step(.Terminating)
        #expect(machine.snapshot == done)
        #expect(try run.runToCompletion(maximumSteps: 1) == 1)
        #expect(run.snapshot == done)
    }

    @Test("the finished process keeps whole-model weak fairness over the control variable in the export")
    func implicitTerminalHasSameFormalExport() throws {
        let implicit = try CheckedTurn(machine: ImplicitTerminationCounter.Machine.self, in: "ImplicitTerminationFixtures.swift").bundle
        #expect(implicit.tla.contains("vars == <<value, position>>"))
        #expect(implicit.tla.contains("WF_vars(Next)"))
        #expect(implicit.tla.contains("WF_vars(advance)"))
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
        try machine.step(action)
        #expect(transitionBefore.count == 0)
        #expect(machine.state.count == 1)
    }

    @Test("a generated machine accepts one declared initial state")
    func generatedMachineAcceptsDeclaredInitialState() throws {
        var machine = try SeededCounterMachine.Machine.makeMachine(.init(value: 2))

        #expect(machine.state.value == 2)
        try machine.step(.advance)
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
