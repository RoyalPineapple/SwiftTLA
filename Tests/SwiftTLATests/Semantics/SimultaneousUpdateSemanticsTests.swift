import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Simultaneous update semantics")
struct SimultaneousUpdateSemanticsTests {
    @Test("an undefined right-hand side blocks compilation")
    func undefinedRightHandSideBlocksCompilation() {
        let reject = NamedAction(name: "reject", body: .and(
            .assign(.named("left"), .add(.variable("left"), .int(1))),
            .assign(.named("right"), .variable("missing"))))
        let spec = TLASpec(name: "RejectedUpdate",
            variables: [.init(name: "left", initial: .int(1)), .init(name: "right", initial: .int(2))],
            actions: [reject], invariants: [])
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
