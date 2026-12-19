import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// The expected text in this suite is written by hand from the model in `program(definition:)`.
/// UNVERIFIED-TEXT: the expectations were written for the builder spelling of this model; the struct model below
/// names its helper's parameter `value0` so the definition reads as before.
struct AlgorithmDefinitionNameExportTests {
    /// One sequential process with one step that calls the model's only helper.
    private func program(definition: String) throws -> IRProgram {
        let source = """
            @TLAModel
            struct NamedSteps {
                private(set) var count = 0

                @TLAName("NamedSteps") @Process
                private static func run() async throws {
                    try await advance()
                }

                @Step private mutating func advance() {
                    count = Self.\(definition)(count)
                }

                static func \(definition)(_ value0: Int) -> Int { value0 + 1 }
            }
            """
        return try CompiledModel(fixtureSource: source, declarationNamed: "NamedSteps").program
    }

    // The action must commit the same checked increment that supplies its overflow report, without evaluating
    // the raw call a second time.
    private func expectCheckedIncrement(_ source: String, action: String) {
        let call = "__SwiftTLACheckedCall0([site |-> 0, operands |-> <<>>, value |-> count])"
        #expect(source.contains("__SwiftTLACheckedCall0Cell2 == [site |-> 0, operands |-> <<>>, value |-> 1]"))
        #expect(source.contains("value |-> (__SwiftTLACheckedCall0Cell1.value + __SwiftTLACheckedCall0Cell2.value)"))
        #expect(source.contains("\n\(action) == (((pc = \"advance\")) = TRUE /\\ "
            + "(LET __SwiftTLACheckedCall0Result == \(call) IN IF __SwiftTLACheckedCall0Result.site = 0 THEN "
            + "(LET __atomic_0 == __SwiftTLACheckedCall0Result.value IN "
            + "((TRUE /\\ count' = __atomic_0) /\\ pc' = \"Done\")) ELSE FALSE))\n"))
        #expect(source.contains("\n__SwiftTLAOverflowOperands0 == \(call).operands\n"))
    }

    @Test("a definition of a model with an algorithm is exported under the author's name")
    func exportsAuthoredNameBesideAnAlgorithm() throws {
        let text = try program(definition: "Increment").renderModule().renderedModuleSource
        #expect(text.contains("\nRECURSIVE Increment(_)\n"))
        #expect(text.contains("\nIncrement(value0) == (value0 + 1)\n"))
        #expect(!text.contains("resolvedFunction"))
        expectCheckedIncrement(text, action: "advance")
    }
}
