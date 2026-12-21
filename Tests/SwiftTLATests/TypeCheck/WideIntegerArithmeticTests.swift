import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

struct WideIntegerArithmeticTests {
    @Test("Scalar wide subtraction and multiplication use a configured integer word")
    func configuredProductsAndDifferences() throws {
        let turn = try CheckedTurn(machine: WideIntegerArithmeticModel.Machine.self, in: "WideIntegerArithmeticFixtures.swift")
        #expect(turn.bundle.tla.contains(ConfiguredInt64.declaration))
        #expect(turn.bundle.tla.contains("__SwiftIntMultiply(input, input)"))
        #expect(turn.bundle.tla.contains("__SwiftIntSubtract(negative, input)"))
        var machine = try WideIntegerArithmeticModel.Machine.makeMachine()
        try machine.send(.compute)
        #expect(machine.state.product == 4_294_836_225)
        #expect(machine.state.difference == -4_294_967_295)
    }

    @Test("TLC completes the wide arithmetic graph without overflowing a limb operation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCGraph() throws {
        typealias Machine = WideIntegerArithmeticModel.Machine
        let scenario = CheckRequest<Machine>("WideArithmetic", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try checkedScenario(scenario, in: "WideIntegerArithmeticFixtures.swift")
        #expect(rendered.checkNames == ["ExpectedResult"])
        let (distinct, output) = try pinnedTLCDistinctStates(rendered.tlaBundle, id: "wide-subtract-and-multiply")
        #expect(distinct == 2, "\(output)")
    }

    @Test("TLC observes the generated evaluation guard on machine overflow",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCOverflow() throws {
        let bundle = try CheckedTurn(machine: WideIntegerOverflowModel.Machine.self, in: "WideIntegerArithmeticFixtures.swift").bundle
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "wide-arithmetic-overflow")
        #expect(outcome == .safetyViolation, "\(output)")
        #expect(output.contains("Invariant compute_defined is violated"), "\(output)")
    }

    // The action runs as the author's Swift method, where an overflowing product stops the process, so only the two
    // starts at the limits are sent; the TLC test below checks the export's overflow on both sides.
    @Test("Multiplication reaches both signed limits")
    func productAtSignedBounds() throws {
        let starts = try WideProductLimitModel.Machine.initialMachines()
        #expect(starts.count == 4)
        for var start in starts {
            let operand = start.state.operand
            let arithmetic = operand.multipliedReportingOverflow(by: 8)
            if !arithmetic.overflow {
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
        typealias Machine = WideProductLimitModel.Machine
        let request = CheckRequest<Machine>("limits", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try checkedScenario(request, in: "WideIntegerArithmeticFixtures.swift")
        #expect(rendered.checkNames == ["ProductAtLimit"])
        let bundle = rendered.tlaBundle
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
            let config = bundle.cfg.replacingOccurrences(of: "SPECIFICATION Spec", with: "INIT \(initial)\nNEXT Next")
            try #require(config != bundle.cfg)
            #expect(config.contains("INVARIANT TypeOK"))
            #expect(config.contains("INVARIANT multiply_defined"))
            #expect(config.contains("INVARIANT ProductAtLimit\n"))
            let (outcome, output) = try pinnedTLCRun(modules: modules, root: root.name, cfg: config,
                id: "wide-product-\(initial)", dependencies: dependencies)
            if initial == "QualifiedLimits" {
                #expect(outcome == .completed, "\(output)")
                #expect(output.contains(" 4 distinct states found"), "\(output)")
            } else {
                #expect(outcome == .safetyViolation, "\(output)")
                #expect(output.contains("Invariant multiply_defined is violated"), "\(output)")
            }
        }
    }
}
