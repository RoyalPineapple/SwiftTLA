import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

/// The expected text in this suite is written by hand from the model in `program(definition:)`.
struct AlgorithmDefinitionNameExportTests {
    /// One sequential algorithm with one step that calls the model's only definition.
    private func program(definition: String) throws -> IRProgram {
        let count = Var<Int>("count")
        let spec = TLASpec("NamedSteps") {
            Variable(count, 0)
            FormalDefinition(definition, taking: Int.self) { input in input + 1 }
            Algorithm("NamedSteps") {
                Do(TestControlLabel.advance) { Assign(count, to: FormalCall(as: Int.self, definition, count)) }
            }
        }
        return try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
    }

    private func exports(_ program: IRProgram) throws -> (direct: String, plusCal: String) {
        let module = try program.renderModule()
        return (module.renderedModuleSource, try #require(try program.renderAuthoredPlusCal(declarations: module)).text)
    }

    // PlusCal calls the named definition. The direct action must commit the same checked
    // increment that supplies its overflow report, without evaluating the raw call a second time.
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

    @Test("a definition of a model with an algorithm is exported under the author's name in both modules")
    func exportsAuthoredNameBesideAnAlgorithm() throws {
        let exports = try exports(program(definition: "Increment"))
        for text in [exports.direct, exports.plusCal] {
            #expect(text.contains("\nRECURSIVE Increment(_)\n"))
            #expect(text.contains("\nIncrement(value0) == (value0 + 1)\n"))
            #expect(!text.contains("resolvedFunction"))
        }
        expectCheckedIncrement(exports.direct, action: "advance")
        #expect(exports.plusCal.contains("with (__atomic_0 = Increment(count)) {"))
    }

    @Test("a definition named like a declaration of the PlusCal translation keeps its generated name",
        arguments: ["ProcSet", "Termination", "defaultInitValue", "advance", "NamedSteps", "count_", "advance_N"])
    func keepsGeneratedNameForTranslatorName(_ definition: String) throws {
        let exports = try exports(program(definition: definition))
        for text in [exports.direct, exports.plusCal] {
            #expect(text.contains("\nRECURSIVE __NamedSteps_resolvedFunction0(_)\n"))
            #expect(text.contains("\n__NamedSteps_resolvedFunction0(value0) == (value0 + 1)\n"))
            #expect(!text.contains("\(definition)("))
        }
        // The label stays "advance" even when the definition occupies the action's preferred name.
        expectCheckedIncrement(exports.direct, action: definition == "advance" ? "advance__2" : "advance")
        #expect(exports.plusCal.contains("with (__atomic_0 = __NamedSteps_resolvedFunction0(count)) {"))
    }
}
