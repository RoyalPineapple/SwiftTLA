@testable import SwiftTLAModelExpansion
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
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
}
