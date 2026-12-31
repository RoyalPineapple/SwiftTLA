import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct LexicalBindingTests {
    @Test("successive saved values keep distinct identities and types after an assignment")
    func preservesSavedValues() throws {
        var machine = try SavedValuesMachine(configuredWith: .init())
        try machine.step(.save)
        #expect(machine.value == 9)
        #expect(machine.result == 123)
        #expect(machine.valid)
        let graph = try ReachabilityGraph(initialMachines: SavedValuesMachine.initialMachines(), maximumStates: 2)
        #expect(graph.transitions.count == 2)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.keys.contains(machine.snapshot))
    }
}
