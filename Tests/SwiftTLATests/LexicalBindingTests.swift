import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct LexicalBindingTests {
    private func definitions(in action: CompiledActionExpr) -> [(id: BinderID, value: CompiledExpression)] {
        var result: [(id: BinderID, value: CompiledExpression)] = []
        var pending = [action]
        while let node = pending.popLast() {
            switch node {
            case .define(let id, let value, let child):
                result.append((id, value))
                pending.append(child)
            case .and(let left, let right), .or(let left, let right),
                 .ifElse(_, let left, let right): pending += [right, left]
            default: break
            }
        }
        return result
    }

    @Test("successive saved values keep distinct identities and types after an assignment")
    func preservesSavedValues() throws {
        var machine = try SavedValuesMachine.Machine.makeMachine()
        try machine.send(.save)
        #expect(machine.state.value == 9)
        #expect(machine.state.result == 123)
        #expect(machine.state.valid)
        let graph = try ReachabilityGraph(initialMachines: SavedValuesMachine.Machine.initialMachines(), maximumStates: 2)
        #expect(graph.transitions.count == 2)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.keys.contains(machine.snapshot))
    }
}
