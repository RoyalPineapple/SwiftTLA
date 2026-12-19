import SwiftTLA
import Testing

@Suite("Checked summation semantics")
struct CheckedSummationSemanticsTests {
    @Test("The TLA export reports an overflowing sum")
    func overflowingSumHasMatchedFailure() throws {
        let rendered = try compiledFixture(CheckedSummationOverflowModel.self, in: "CheckedSummationSemanticsFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames.contains("__SwiftTLAEvaluationOK"))
        let declarations = rendered.tlaBundle.root.tla.split(separator: "\n")
        let failure = try #require(declarations.first { $0.hasPrefix("__SwiftTLAOverflowFailure0 ==") })
        let operands = try #require(declarations.first { $0.hasPrefix("__SwiftTLAOverflowOperands0 ==") })
        #expect(failure.contains("SumFunctionOnSet(values"))
        #expect(failure.contains(TLAValue.int(Int.max).description))
        #expect(operands.contains("CHOOSE __SwiftTLASum_candidate"))
        #expect(operands.contains("Cardinality("))
        #expect(declarations.contains("__SwiftTLAOverflowOperation0 == \"summation\""))
    }

    @Test("A missing function value fails before summation in the TLA export")
    func missingFunctionValueHasMatchedFailure() throws {
        let rendered = try compiledFixture(CheckedSummationMissingFunctionValueModel.self, in: "CheckedSummationSemanticsFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames.contains("__SwiftTLAEvaluationOK"))
        let declarations = rendered.tlaBundle.root.tla.split(separator: "\n")
        let failure = try #require(declarations.first {
            $0.hasPrefix("__SwiftTLAFunctionArgumentOutsideDomainFailure0 ==")
        })
        let overflow = try #require(declarations.first { $0.hasPrefix("__SwiftTLAOverflowFailure0 ==") })
        #expect(failure.contains("\\subseteq DOMAIN (values)"))
        #expect(overflow.contains("IF ({0, 1} \\subseteq DOMAIN (values)) THEN"))
    }
}
