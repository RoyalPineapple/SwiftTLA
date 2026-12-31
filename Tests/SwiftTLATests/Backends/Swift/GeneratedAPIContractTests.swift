import SwiftTLACompilerSupport
import SwiftSyntaxBuilder
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
@testable import SwiftTLA

@Suite("Generated Swift API contracts")
struct GeneratedAPIContractTests {
    @Test("Generated cases preserve readable names and disambiguate Swift identifiers")
    func generatedCaseNames() {
        let names = ["nodeA", "nodeB", "node-a", "node_a", "class", "init", "1"]
        #expect(GeneratedMachineAPI.generatedIdentifiers(names, fallback: "modelValue") == [
            "nodeA", "nodeB", "node_a", "node_a_2", "`class`", "modelValue_init", "modelValue_1"
        ])
    }
}
