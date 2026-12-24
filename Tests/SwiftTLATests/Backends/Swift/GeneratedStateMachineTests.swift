import Foundation
import SwiftTLACheckedModel
import Testing
@testable import SwiftTLA

struct GeneratedStateMachineTests {
    @Test("A process executes in an external consumer")
    func processCompilesExternally() throws {
        let build = try runExternalConsumer("ProcessConsumer")

        #expect(build.status == 0, Comment(rawValue: build.output))
    }

    @Test("A model's expansion names Swift's own types where the model's file shadows them")
    func primitiveShadowingCompilesExternally() throws {
        let build = try runExternalConsumer("PrimitiveShadowingConsumer")

        #expect(build.status == 0, Comment(rawValue: build.output))
        #expect(build.output.split(whereSeparator: \.isNewline).contains("Primitive shadowing passed"))
    }

    @Test("@TLAName on the external consumer's process retains the formal and display names")
    func processNameNamesTheAlgorithm() throws {
        let source = testSourceFile("../Fixtures/ExternalConsumerContracts/Sources/ProcessConsumer/main.swift")
        let model = try checkedModel(source: String(contentsOf: source, encoding: .utf8), declaration: "Counter", file: source.path)
        #expect(model.processes.map(\.name.swift) == ["count"])
        #expect(model.processes.map(\.formalName) == ["counterAlgorithm"])
        #expect(model.processes.map { $0.name.displayLabel ?? $0.formalName } == ["counterAlgorithm"])
    }

    @Test("@TLAModel generates a parameterized action")
    func modelParameterizedAction() throws {
        var machine = try SingleParameterActionMachine.Machine.makeMachine()
        try machine.step(.select(choice: 1))
        #expect(machine.state.value == 1)
    }

    @Test("Generated actions retain every declared parameter")
    func generatedActionsRetainEveryDeclaredParameter() throws {
        var enabled = try ThreeParameterActionMachine.Machine.makeMachine()
        try enabled.step(.transfer(source: 2, destination: 20, amount: 200))
        #expect(enabled.state.value == 1)
        let turn = try CheckedTurn(machine: ThreeParameterActionMachine.Machine.self, in: "GeneratedStateMachineFixtures.swift")
        let action = try #require(turn.checked.actions.first { $0.name.swift == "transfer" })
        #expect(action.parameters.map(\.name.swift) == ["source", "destination", "amount"])

        var invalidMiddleParameter = try ThreeParameterActionMachine.Machine.makeMachine()
        let before = invalidMiddleParameter.state
        #expect(throws: GeneratedMachineError.self) {
            try invalidMiddleParameter.step(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(invalidMiddleParameter.state.value == 0)
        #expect(invalidMiddleParameter.state == before)
    }

    @Test("Three-parameter actions preserve one contract across compilation, generated execution, and rendering")
    func threeParameterActionIsConsistentAcrossEveryExecutionPath() throws {
        let expectedArguments: [[TLAValue]] = [
            [.int(1), .int(10), .int(100)], [.int(1), .int(10), .int(200)],
            [.int(1), .int(20), .int(100)], [.int(1), .int(20), .int(200)],
            [.int(2), .int(10), .int(100)], [.int(2), .int(10), .int(200)],
            [.int(2), .int(20), .int(100)], [.int(2), .int(20), .int(200)]
        ]
        let turn = try CheckedTurn(machine: EndToEndThreeParameterActionMachine.Machine.self, in: "GeneratedStateMachineFixtures.swift")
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

        let exportedName = try turn.action("transfer")
        #expect(try initialActions.map { try machine.formalCall(for: $0).name } == Array(repeating: exportedName, count: 8))
        #expect(try turn.definition("Next") ==
            #"\E source \in {1, 2} : \E destination \in {10, 20} : \E amount \in {100, 200} : transfer(source, destination, amount)"#)
        #expect(try turn.definition(exportedName) == "value' = source + destination + amount")

        var generatedMachine = try EndToEndThreeParameterActionMachine.Machine.makeMachine()
        let before = generatedMachine.state
        try generatedMachine.step(.transfer(source: 2, destination: 20, amount: 200))
        #expect(generatedMachine.state.value == 222)
        #expect(throws: GeneratedMachineError.self) {
            try generatedMachine.step(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(generatedMachine.state.value == 222)
        #expect(before.value == 0)
    }

    @Test("Generated machine preserves typed actions, transitions, and state after rejection")
    func generatedMachineUsesCheckedThreeArgumentActions() throws {
        var machine = try ThreeParameterActionMachine.Machine.makeMachine()
        let action = ThreeParameterActionMachine.Action.transfer(source: 2, destination: 20, amount: 200)
        let transitionBefore = machine.state
        try machine.step(action)

        #expect(transitionBefore.value == 0)
        #expect(machine.state.value == 1)

        let before = machine.state
        #expect(throws: GeneratedMachineError.self) {
            try machine.step(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(machine.state == before)
    }

    @Test("Sending a parameterized action updates the generated state")
    func generatedExecutionPreservesParameterizedTransition() throws {
        var machine = try EndToEndThreeParameterActionMachine.Machine.makeMachine()
        let before = machine.state

        let transitionBefore = machine.state
        try machine.step(.transfer(source: 2, destination: 20, amount: 200))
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
        try machine.step(.transfer(source: 2, destination: 20, amount: 200))

        let actor = try await ThreeParameterActionMachine.Machine.Actor()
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
            try machine.step(.transfer(source: 2, destination: 30, amount: 200))
            Issue.record("Expected rejected machine action")
        } catch {
            #expect(error is GeneratedMachineError)
        }
        #expect(machine.state == machineBefore)

        let actor = try await ThreeParameterActionMachine.Machine.Actor()
        let actorBefore = await actor.state
        // 30 is outside the parameter's domain: the actor refuses it before any step.
        await #expect(throws: MachineActorError.outOfDomain) {
            try await actor.send(.transfer(source: 2, destination: 30, amount: 200))
        }
        #expect(await actor.state == actorBefore)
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
        try machine.step(.tick)
        #expect(machine.state.pc == 2)
        let graph = try ReachabilityGraph(initialMachines: GeneratedAlgorithmMachine.Machine.initialMachines(), maximumStates: 100)
        #expect(graph.initialStates.count == 1)
        #expect(graph.transitions.count == 2)
        #expect(graph.safetyViolations.isEmpty)
    }

}
