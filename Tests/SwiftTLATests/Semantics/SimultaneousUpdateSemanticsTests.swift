import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Simultaneous update semantics")
struct SimultaneousUpdateSemanticsTests {
    @Test("an undefined right-hand side blocks compilation")
    func undefinedRightHandSideBlocksCompilation() {
        let left = Var<Int>("left")
        let right = Var<Int>("right")
        let spec = TLASpec("RejectedUpdate") {
            Variable(left, 1)
            Variable(right, 2)
            Action("reject") {
                left.becomes(left + 1)
                ActionExpr.assign(.named(right.name), .variable("missing"))
            }
        }
        do {
            _ = try spec.compile()
            Issue.record("Expected a binding diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unknownReference)
            #expect(diagnostic.stage == .binding)
        } catch {
            Issue.record("Expected CompilationDiagnostic, got \(error)")
        }
    }
}
