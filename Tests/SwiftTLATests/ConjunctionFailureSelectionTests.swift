import SwiftTLACompilerSupport
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("Conjunction failure selection")
struct ConjunctionFailureSelectionTests {
    @Test("Generated TLA+ selects guard and body failures in evaluation order", arguments: [false, true])
    func guardedFailureSelection(fallibleGuard: Bool) throws {
        let condition: StateExpr = fallibleGuard
            ? .equal(.add(.variable("value"), .int(1)), .int(0))
            : .equal(.variable("value"), .int(0))
        let specification = TLASpec(name: "GuardedFailure", variables: [
            .init(name: "value", initial: .int(0)),
        ], actions: [.init(name: "step", body: .and(
            .guard_(condition),
            .assign(.named("value"), .add(.int(.max), .int(1)))))], invariants: [])
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        guard case .and(.guard_(_), _) = try #require(program.behavior.actions.first).body else {
            Issue.record("The compiled action did not retain the guarded conjunction")
            return
        }
        let output = try program.renderModule()
        #expect(ConfiguredInt64.isDeclared(in: output.renderedModuleSource) == !fallibleGuard)
        let bodySite = fallibleGuard ? "0_1" : "0"
        for prefix in ["__SwiftTLAOverflowFailure0", "__SwiftTLAOverflowOperands\(bodySite)", "__SwiftTLAAnyEvaluationFailure0"] {
            let declarations = output.evaluationFailureDeclarations.filter { $0.hasPrefix("\(prefix) == ") }
            #expect(!declarations.isEmpty)
            #expect(declarations.allSatisfy { output.renderedModuleSource.components(separatedBy: $0).count == 2 })
        }
    }
}
