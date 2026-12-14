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
        try machine.send(.Terminating)
        #expect(machine.state.value == 4)
    }

    @Test("an omitted terminal label is a real case and the same control edge")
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
        #expect(ExplicitTerminationCounter.Action.allCases.map(\.rawValue) == ["advance", "Terminating"])

        var machine = try Counter.Machine.makeMachine()
        var explicit = try ExplicitTerminationCounter.Machine.makeMachine()
        let scopes = try machine.fairnessConditions()
        let explicitScopes = try explicit.fairnessConditions()
        #expect(scopes.map(\.name) == ["Next"])
        #expect(explicitScopes.map(\.name) == ["Next"])
        let scope = try #require(scopes.first)
        let explicitScope = try #require(explicitScopes.first)
        #expect(!scope.isStrong && !explicitScope.isStrong)
        #expect(scope.matches(.advance) && scope.matches(.Terminating))
        #expect(explicitScope.matches(.advance) && explicitScope.matches(.Terminating))
        var implicitRun = machine
        var explicitRun = explicit
        let implicitStart = machine.snapshot
        let explicitStart = explicit.snapshot
        #expect(try machine.enabledActions() == [.advance])
        #expect(try explicit.enabledActions() == [.advance])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.Terminating) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try explicit.send(.Terminating) }
        #expect(machine.snapshot == implicitStart && explicit.snapshot == explicitStart)

        try machine.send(.advance)
        try explicit.send(.advance)
        let done = machine.snapshot
        let explicitDone = explicit.snapshot
        #expect(machine.state.value == 1)
        #expect(try machine.formalProjection(of: done) == explicit.formalProjection(of: explicitDone))
        #expect(try machine.enabledActions() == [.Terminating])
        #expect(try explicit.enabledActions() == [.Terminating])
        let edges = try machine.successors()
        let explicitEdges = try explicit.successors()
        #expect(edges.map(\.action).map(label) == ["Terminating"])
        #expect(explicitEdges.map(\.action.rawValue) == ["Terminating"])
        #expect(edges.map(\.machine.snapshot) == [done])
        #expect(explicitEdges.map(\.machine.snapshot) == [explicitDone])
        #expect(try machine.formalCall(for: .Terminating) == FormalActionCall(name: "Terminating", arguments: []))
        #expect(try explicit.formalCall(for: .Terminating) == machine.formalCall(for: .Terminating))
        #expect(try machine.successor(for: .Terminating, matching: done)?.snapshot == done)
        #expect(try explicit.successor(for: .Terminating, matching: explicitDone)?.snapshot == explicitDone)
        try machine.send(.Terminating)
        try explicit.send(.Terminating)
        #expect(machine.snapshot == done)
        #expect(explicit.snapshot == explicitDone)
        #expect(try implicitRun.runToCompletion(maximumSteps: 1) == 1)
        #expect(try explicitRun.runToCompletion(maximumSteps: 1) == 1)
        #expect(implicitRun.snapshot == done && explicitRun.snapshot == explicitDone)
    }

    @Test("omitting the terminal case preserves the exported control graph and configuration")
    func implicitTerminalHasSameFormalExport() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("ImplicitTerminationFixtures.swift"), encoding: .utf8)
        let sameName = source.replacingOccurrences(of: "ExplicitTerminationCounter", with: "ImplicitTerminationCounter")
            .components(separatedBy: "@TLAModel").last ?? ""
        let explicit = try CompiledModel(source: "@TLAModel" + sameName, declarationNamed: "ImplicitTerminationCounter")
            .render().tlaBundle
        let implicit = try compiledFixture(ImplicitTerminationCounter.self, in: "ImplicitTerminationFixtures.swift")
            .render().tlaBundle
        #expect(implicit == explicit)
        #expect(implicit.tla.contains("WF_<<value, pc>>(Next)"))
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
