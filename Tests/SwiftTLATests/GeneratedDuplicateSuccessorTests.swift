@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax

struct GeneratedDuplicateSuccessorTests {
    @Test("a generated machine coalesces identical successors for one action")
    func generatedMachineSendsOneSemanticTransition() throws {
        var machine = try GeneratedDuplicateSuccessor.Machine.makeMachine()

        let transitionBefore = machine.state
        try machine.send(.choose)

        #expect(transitionBefore.selected == 0)
        #expect(machine.state.selected == 1)

        let initial = try GeneratedDuplicateSuccessor.Machine.makeMachine()
        var context = CheckingContext(registers: try initial.initialCheckingRegisters())
        let listed = try initial.successors(checking: &context)
        var visited: [GeneratedDuplicateSuccessor.Machine.Snapshot] = []
        let found = try initial.visitSuccessors(checking: &context) { _, successor in
            visited.append(successor.snapshot)
            return true
        }
        #expect(found)
        #expect(listed.count == 1)
        #expect(visited == [listed[0].machine.snapshot])
        #expect(visited[0].state == machine.state)
    }

    @Test("compiled exploration retains one labeled edge for identical derivations")
    func compiledGraphSendsOneSemanticTransition() throws {
        let compilation = try syntaxSpecification(GeneratedDuplicateSuccessor.self, in: "GeneratedStateMachineFixtures.swift")
        let configuration = try FiniteExplorationConfiguration(
            maximumStateLimit: 4,
            symmetryReduction: .disabled
        )
        let exploration = try ModelChecker(
            compilation: compilation,
            configuration: configuration
        ).explore()
        let initial = try #require(exploration.initialStateIDs.first)
        let outgoing = try #require(exploration.graph.transitions[initial])

        #expect(exploration.graph.states.count == 2)
        #expect(outgoing.count == 1)
    }
}
