@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct LexicalScopeBoundaryTests {
    @Test("Lowering reports a name that only a sibling operand declares as out of scope")
    func siblingNameIsOutOfScope() throws {
        let one = StateExpr.equal(.variable("local"), .int(1))
        func model(second: StateExpr) -> TLASpec {
            TLASpec(name: "SiblingName", variables: [.init(name: "count", initial: .int(0))], actions: [],
                invariants: [.init(name: "Local", body: .and(.letValue("local", .int(1), one), second))])
        }
        _ = try Pipeline.lower(model(second: .letValue("local", .int(1), one)))
        do {
            _ = try Pipeline.lower(model(second: one))
            Issue.record("The second operand resolved the first operand's declaration")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .outOfScopeReference)
            #expect(diagnostic.stage == .binding)
            #expect(diagnostic.actual == "unresolved name 'local'")
        }
    }
}
