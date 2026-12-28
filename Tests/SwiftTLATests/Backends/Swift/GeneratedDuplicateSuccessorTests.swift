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
        try machine.step(.choose)

        #expect(transitionBefore.selected == 0)
        #expect(machine.state.selected == 1)

        let initial = try GeneratedDuplicateSuccessor.Machine.makeMachine()
        var raw: [GeneratedDuplicateSuccessor.Machine.Snapshot] = []
        try initial.visitOutcomes(for: nil) { outcome in
            if case .step(let move) = outcome { raw.append(move.successor.snapshot) }
            return true
        }
        let listed = try initial.successors()
        var visited: [GeneratedDuplicateSuccessor.Machine.Snapshot] = []
        let found = try initial.visitSuccessors { _, successor in
            visited.append(successor.snapshot)
            return true
        }
        #expect(found)
        try #require(listed.count == 1)
        #expect(raw.count > 1 && raw.allSatisfy { $0 == listed[0].machine.snapshot })
        #expect(visited == [listed[0].machine.snapshot])
        #expect(visited[0].state == machine.state)
    }
}
