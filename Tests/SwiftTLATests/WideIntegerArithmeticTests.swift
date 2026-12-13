@testable import SwiftTLA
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
        for var start in try WideIntegerOverflowModel.Machine.initialMachines() {
            let before = start.snapshot
            let operand = start.state.operand
            let operation: NativeMachineEvaluationError.IntegerOperation = operand == .max ? .subtraction : .multiplication
            #expect(throws: NativeMachineEvaluationError.integerOverflow(operation, operands: [operand, -1])) {
                try start.send(.compute)
            }
            #expect(start.snapshot == before)
        }
    }

    @Test("TLC completes the wide arithmetic graph without overflowing a limb operation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCGraph() throws {
        typealias Machine = WideIntegerArithmeticModel.Machine
        let scenario = Machine.ValidationScenario.run("WideArithmetic", checking: Set(Machine.Property.allCases), deadlock: nil)
        let rendered = try compiledFixture(WideIntegerArithmeticModel.self, in: "WideIntegerArithmeticFixtures.swift")
            .render(validation: scenario)
        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: "wide-subtract-and-multiply")
        #expect(distinct == 2, output)
    }

    @Test("TLC observes the generated evaluation guard on machine overflow",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCOverflow() throws {
        let rendered = try compiledFixture(WideIntegerOverflowModel.self, in: "WideIntegerArithmeticFixtures.swift").render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "wide-arithmetic-overflow")
        #expect(outcome == .safetyViolation, output)
        #expect(output.contains("Invariant __SwiftTLAEvaluationOK is violated"), output)
    }
}
