import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct WideIntegerArithmeticTests {
    @Test("Scalar wide subtraction and multiplication use a configured integer word")
    func configuredProductsAndDifferences() throws {
        let rendered = try compiledFixture(WideIntegerArithmeticModel.self, in: "WideIntegerArithmeticFixtures.swift").render()
        #expect(rendered.tlaBundle.root.tla.contains(ConfiguredInt64.declaration))
        var machine = try WideIntegerArithmeticModel.Machine.makeMachine()
        try machine.send(.compute)
        #expect(machine.state.product == 4_294_836_225)
        #expect(machine.state.difference == -4_294_967_295)
    }

    @Test("Subtraction and multiplication report their own overflow including the ordered operands")
    func nativeOverflow() throws {
        let starts = try WideIntegerOverflowModel.Machine.initialMachines()
        try #require(Set(starts.map(\.state.operand)) == [Int.min, Int.max])
        for var start in starts {
            let before = start.snapshot
            let operand = start.state.operand
            let operation: NativeMachineEvaluationError.IntegerOperation = operand == .max ? .subtraction : .multiplication
            let expected = NativeMachineEvaluationError.integerOverflow(operation, operands: [operand, -1])
            try #require(throws: expected) { try start.send(.compute) }
            try #require(start.snapshot == before)
        }
        print("Semantic probe · arithmetic-overflow · subtraction and multiplication retain ordered operands and preserve the snapshot")
    }

    @Test("TLC completes the wide arithmetic graph without overflowing a limb operation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCGraph() throws {
        typealias Machine = WideIntegerArithmeticModel.Machine
        let scenario = Machine.ValidationScenario.run("WideArithmetic", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try compiledFixture(WideIntegerArithmeticModel.self, in: "WideIntegerArithmeticFixtures.swift")
            .render(validation: scenario)
        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: "wide-subtract-and-multiply")
        #expect(distinct == 2, "\(output)")
    }

    @Test("TLC observes the generated evaluation guard on machine overflow",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCOverflow() throws {
        let rendered = try compiledFixture(WideIntegerOverflowModel.self, in: "WideIntegerArithmeticFixtures.swift").render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "wide-arithmetic-overflow")
        #expect(outcome == .safetyViolation, "\(output)")
        #expect(output.contains("Invariant __SwiftTLAEvaluationOK is violated"), "\(output)")
    }

    @Test("Multiplication distinguishes both signed overflow thresholds")
    func productAtSignedBounds() throws {
        for var start in try WideProductLimitModel.Machine.initialMachines() {
            let before = start.snapshot
            let operand = start.state.operand
            let arithmetic = operand.multipliedReportingOverflow(by: 8)
            if arithmetic.overflow {
                #expect(throws: NativeMachineEvaluationError.integerOverflow(.multiplication, operands: [operand, 8])) {
                    try start.send(.multiply)
                }
                #expect(start.snapshot == before)
            } else {
                try start.send(.multiply)
                #expect(start.state.computed)
                #expect(start.state.result == arithmetic.partialValue)
                #expect(start.state.result == (operand < 0 ? Int.min : Int.max - 7))
            }
        }
    }

    @Test("TLC preserves both boundary products and rejects overflow on each side",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCProductAtSignedBounds() throws {
        let rendered = try compiledFixture(WideProductLimitModel.self, in: "WideIntegerArithmeticFixtures.swift").render()
        let bundle = try rendered.tlaBundle(checking: ["ProductAtLimit"], checkDeadlock: false)
        let root = bundle.root
        let minProductOperand = Int.min / 8
        let maxProductOperand = Int.max / 8
        let accepted = [minProductOperand, maxProductOperand].map(ConfiguredInt64.literal).joined(separator: ", ")
        let positiveOverflow = ConfiguredInt64.literal(maxProductOperand + 1)
        let negativeOverflow = ConfiguredInt64.literal(minProductOperand - 1)
        let controls = """
        QualifiedLimits == Init /\\ operand \\in {\(accepted)}
        TooLarge == Init /\\ operand = \(positiveOverflow)
        TooSmall == Init /\\ operand = \(negativeOverflow)
        """
        try #require(root.tla.components(separatedBy: "\n====").count == 2)
        let source = root.tla.replacingOccurrences(of: "\n====", with: "\n\(controls)\n====")
        guard case let .compiled(_, _, dependencies) = bundle.provenance else {
            Issue.record("The product limits must exercise the compiler's own module closure")
            return
        }
        let modules = bundle.files.map { ($0.name, $0.name == root.name ? source : $0.tla) }
        for initial in ["QualifiedLimits", "TooLarge", "TooSmall"] {
            let config = """
            INIT \(initial)
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT TypeOK __SwiftTLAEvaluationOK ProductAtLimit
            """
            let (outcome, output) = try pinnedTLCRun(modules: modules, root: root.name, cfg: config,
                id: "wide-product-\(initial)", dependencies: dependencies)
            if initial == "QualifiedLimits" {
                #expect(outcome == .completed, "\(output)")
                #expect(output.contains(" 4 distinct states found"), "\(output)")
            } else {
                #expect(outcome == .safetyViolation, "\(output)")
                #expect(output.contains("Invariant __SwiftTLAEvaluationOK is violated"), "\(output)")
            }
        }
    }
}
