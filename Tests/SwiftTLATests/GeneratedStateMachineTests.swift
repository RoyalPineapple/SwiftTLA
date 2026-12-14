@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import Foundation
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

struct GeneratedStateMachineTests {
    @Test("#spec bound builders execute in an external consumer")
    func specExpressionMacroCompilesExternally() throws {
        let build = try runExternalConsumer("SpecExpressionMacro")

        #expect(build.status == 0, Comment(rawValue: build.output))
        #expect(build.output.split(whereSeparator: \.isNewline).contains("Primitive shadowing passed"))
    }

    @Test("an algorithm label names the algorithm in the compiled description")
    func algorithmLabelNamesTheAlgorithm() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/ExternalConsumerContracts/Sources/SpecExpressionMacro/main.swift")
        let description = try CompiledModel(contentsOf: source, declarationNamed: "Counter").specification.description
        #expect(description.algorithms.map(\.name) == ["counterAlgorithm"])
        #expect(description.algorithms.map(\.displayName) == ["Counting algorithm"])
    }

    @Test("@TLAModel generates a parameterized action")
    func modelParameterizedAction() throws {
        var machine = try SingleParameterActionMachine.Machine.makeMachine()
        try machine.send(.select(choice: 1))
        #expect(machine.state.value == 1)
    }

    @Test("Generated actions retain every declared parameter")
    func generatedActionsRetainEveryDeclaredParameter() throws {
        var enabled = try ThreeParameterActionMachine.Machine.makeMachine()
        try enabled.send(.transfer(source: 2, destination: 20, amount: 200))
        #expect(enabled.state.value == 1)
        #expect(try syntaxSource(ThreeParameterActionMachine.self, in: "GeneratedStateMachineFixtures.swift").actions[0].bindings.map(\.name) == [
            "source", "destination", "amount"
        ])

        var invalidMiddleParameter = try ThreeParameterActionMachine.Machine.makeMachine()
        let before = invalidMiddleParameter.state
        #expect(throws: GeneratedMachineError.self) {
            try invalidMiddleParameter.send(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(invalidMiddleParameter.state.value == 0)
        #expect(invalidMiddleParameter.state == before)
    }

    @Test("Three-parameter actions preserve one contract across source, compilation, generated execution, and rendering")
    func threeParameterActionIsConsistentAcrossEveryExecutionPath() throws {
        let sourceText = """
        {
            let value = Var<Int>("value")
            Variable(value, 0)
            Action("transfer", parameters: [
                ActionParameter("source", values: [1, 2]),
                ActionParameter("destination", values: [10, 20]),
                ActionParameter("amount", values: [100, 200])
            ]) {
                value.becomes(source + destination + amount)
            }
        }
        """
        let closure = try #require(Parser.parse(source: sourceText).statements.first?.item.as(ClosureExprSyntax.self))
        let parsed = ModelParser.parseSpecClosure(named: "Parsed", closure)
        let value = Var<Int>("value")
        let source = Expr<Int>(.variable("source"))
        let destination = Expr<Int>(.variable("destination"))
        let amount = Expr<Int>(.variable("amount"))
        let sourceSpecification = TLASpec("EndToEndThreeParameterActionMachine") {
            Variable(value, 0)
            Action("transfer", parameters: [
                ActionParameter("source", values: [1, 2]),
                ActionParameter("destination", values: [10, 20]),
                ActionParameter("amount", values: [100, 200])
            ]) {
                value.becomes(source + destination + amount)
            }
        }

        #expect(parsed.diagnostics.isEmpty)
        #expect(parsed.actions.count == 1)
        let parsedAction = try #require(parsed.actions.first)
        #expect(parsedAction.name == sourceSpecification.actions[0].name)
        #expect(parsedAction.body == sourceSpecification.actions[0].body)
        #expect(parsedAction.bindings == sourceSpecification.actions[0].bindings)
        #expect(try syntaxSource(EndToEndThreeParameterActionMachine.self, in: "GeneratedStateMachineFixtures.swift").actions == sourceSpecification.actions)

        let expectedArguments: [[TLAValue]] = [
            [.int(1), .int(10), .int(100)], [.int(1), .int(10), .int(200)],
            [.int(1), .int(20), .int(100)], [.int(1), .int(20), .int(200)],
            [.int(2), .int(10), .int(100)], [.int(2), .int(10), .int(200)],
            [.int(2), .int(20), .int(100)], [.int(2), .int(20), .int(200)]
        ]
        let compilation = try sourceSpecification.compile()
        let machine = try EndToEndThreeParameterActionMachine.Machine.makeMachine()
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 100)
        let initialTransitions = try #require(graph.transitions[machine.snapshot])
        #expect(try initialTransitions.map { try machine.formalCall(for: $0.action).arguments } == expectedArguments)
        let initialActions = try machine.enabledActions()
        let expectedActions: [EndToEndThreeParameterActionMachine.Action] = [
            .transfer(source: 1, destination: 10, amount: 100), .transfer(source: 1, destination: 10, amount: 200),
            .transfer(source: 1, destination: 20, amount: 100), .transfer(source: 1, destination: 20, amount: 200),
            .transfer(source: 2, destination: 10, amount: 100), .transfer(source: 2, destination: 10, amount: 200),
            .transfer(source: 2, destination: 20, amount: 100), .transfer(source: 2, destination: 20, amount: 200)
        ]
        #expect(initialActions == expectedActions)
        #expect(initialTransitions.map(\.action) == expectedActions)
        #expect(try machine.isEnabled(.transfer(source: 2, destination: 20, amount: 200)))
        #expect(try machine.isEnabled(.transfer(source: 2, destination: 30, amount: 200)) == false)

        let renderedCalls = try compilation.productExport().actions
        #expect(renderedCalls.map(\.sourceName) == Array(repeating: "transfer", count: 8))
        #expect(renderedCalls.map(\.arguments) == expectedArguments)
        #expect(renderedCalls.map(\.renderedName) == [
            "transfer__0_0_0", "transfer__0_0_1", "transfer__0_1_0", "transfer__0_1_1",
            "transfer__1_0_0", "transfer__1_0_1", "transfer__1_1_0", "transfer__1_1_1"
        ])

        var generatedMachine = try EndToEndThreeParameterActionMachine.Machine.makeMachine()
        let before = generatedMachine.state
        try generatedMachine.send(.transfer(source: 2, destination: 20, amount: 200))
        #expect(generatedMachine.state.value == 222)
        #expect(throws: GeneratedMachineError.self) {
            try generatedMachine.send(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(generatedMachine.state.value == 222)
        #expect(before.value == 0)
    }

    @Test("Generated machine preserves typed actions, transitions, and state after rejection")
    func generatedMachineUsesCheckedThreeArgumentActions() throws {
        var machine = try ThreeParameterActionMachine.Machine.makeMachine()
        let action = ThreeParameterActionMachine.Action.transfer(source: 2, destination: 20, amount: 200)
        let transitionBefore = machine.state
        try machine.send(action)

        #expect(transitionBefore.value == 0)
        #expect(machine.state.value == 1)

        let before = machine.state
        #expect(throws: GeneratedMachineError.self) {
            try machine.send(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(machine.state == before)
    }

    @Test("Sending a parameterized action updates the generated state")
    func generatedExecutionPreservesParameterizedTransition() throws {
        var machine = try EndToEndThreeParameterActionMachine.Machine.makeMachine()
        let before = machine.state

        let transitionBefore = machine.state
        try machine.send(.transfer(source: 2, destination: 20, amount: 200))
        let after = machine.state

        #expect(transitionBefore.value == 0)
        #expect(machine.state.value == 222)
        #expect(before.value == 0)
        #expect(after.value == 222)
    }

    @Test("Actor applies the same three-argument action as the machine")
    func actorMatchesGeneratedMachineThreeArgumentTransition() async throws {
        var machine = try ThreeParameterActionMachine.Machine.makeMachine()
        let expectedBefore = machine.state
        try machine.send(.transfer(source: 2, destination: 20, amount: 200))

        let actor = try ThreeParameterActionMachine.Machine.Actor()
        let actedBefore = await actor.state
        try await actor.send(.transfer(source: 2, destination: 20, amount: 200))
        let actedAfter = await actor.state

        #expect(actedBefore.value == expectedBefore.value)
        #expect(actedAfter.value == machine.state.value)
    }

    @Test("Rejected generated actions preserve machine and actor state")
    func rejectedActionsDoNotMutate() async throws {
        var machine = try ThreeParameterActionMachine.Machine.makeMachine()
        let machineBefore = machine.state
        do {
            try machine.send(.transfer(source: 2, destination: 30, amount: 200))
            Issue.record("Expected rejected machine action")
        } catch {
            #expect(error is GeneratedMachineError)
        }
        #expect(machine.state == machineBefore)

        let actor = try ThreeParameterActionMachine.Machine.Actor()
        let actorBefore = await actor.state
        await #expect(throws: GeneratedMachineError.self) {
            try await actor.send(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(await actor.state == actorBefore)
    }

    @Test("Fixed-arity action syntax does not type check")
    func fixedArityActionSyntaxDoesNotCompile() throws {
        let build = try buildExternalConsumer("InvalidActionParameterAPI")

        #expect(build.status != 0)
        #expect(build.output.contains("Parameterized action 'singleParameter' requires a parameters list"))
        #expect(build.output.contains("Parameterized action 'multipleParameters' requires a parameters list"))
        #expect(build.output.contains("Parameterized action 'idParameter' requires a parameters list"))
        #expect(build.output.contains("Parameterized action 'namedParameters' requires a parameters list"))
        #expect(build.output.contains("value of type 'NamedAction' has no member 'binding'"))
        #expect(build.output.contains("value of type 'ActionDecl' has no member 'binding'"))
        #expect(build.output.contains("incorrect argument label in call (have 'name:body:binding:', expected 'name:body:bindings:')"))
    }

    @Test("Algorithm initialization produces the expected generated and explored states")
    func generatedAlgorithmInitialState() throws {
        var machine = try GeneratedAlgorithmMachine.Machine.makeMachine()
        #expect(machine.state.pc == 1)
        let projection = try machine.formalProjection(of: machine.snapshot)
        let user = try #require(TLAStateProjection.Token(validating: "pc"))
        let control = try #require(TLAStateProjection.Token(validating: "pc_1"))
        #expect(projection.entries.count == 2)
        #expect(projection.value(for: user) == .int(1))
        #expect(projection.value(for: control) == .string("tick"))
        try machine.send(.tick)
        #expect(machine.state.pc == 2)
        let graph = try ReachabilityGraph(initialMachines: GeneratedAlgorithmMachine.Machine.initialMachines(), maximumStates: 100)
        #expect(graph.initialStates.count == 1)
        #expect(graph.transitions.count == 2)
        #expect(graph.safetyViolations.isEmpty)
    }

}
