import Testing
@testable import SwiftTLACompiler

struct StructPostconditionSourceTests {
    @Test("Formal compilation rejects a postcondition that calls a helper reading model state")
    func rejectsIndirectStateRead() {
        let source = """
        @TLAModel
        struct StatefulPostcondition {
            var count = 0
            @Action("advance") mutating func advance() { count += 1 }
            func currentCount() -> Int { count }

            @Postcondition("Bad")
            func bad(_ summary: MachineValidationSummary<Machine.Property>) -> Bool {
                summary.maximumLevel == currentCount()
            }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "StatefulPostcondition")
            Issue.record("The formal compiler accepted a postcondition with a state-dependent helper.")
        } catch {
            #expect(String(describing: error).contains("A postcondition cannot read model state"))
        }
    }
}
