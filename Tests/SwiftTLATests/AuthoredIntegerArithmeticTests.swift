import SwiftTLA
import Testing

@Suite struct AuthoredIntegerArithmeticTests {
    @Test("Swift division has the same result in raw, typed, state-dependent, and helper expressions")
    func divisionAcrossPlacements() throws {
        let dividend = 5
        let divisor = -2
        let expected = dividend / divisor
        for action: SignedDivisionOutputModel.Action in [.divide, .formalDivide, .formalLocal, .rawLocal, .stateDivide, .helperDivide] {
            var machine = try SignedDivisionOutputModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.quotient == expected, "\(action)")
        }

        var formal = try SignedDivisionOutputModel.Machine.makeMachine()
        try formal.send(.integerDivide)
        #expect(formal.state.quotient == -3)
    }

    @Test("Swift remainder has the dividend's sign and accepts either divisor sign")
    func remainderAcrossPlacements() throws {
        let dividend = -5
        let divisor = 2
        let cases: [(SignedModuloOutputModel.Action, Int)] = [
            (.modulo, dividend % divisor),
            (.literalModulo, dividend % divisor),
            (.negativeModulo, 3 % -divisor),
        ]
        for (action, expected) in cases {
            var machine = try SignedModuloOutputModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.remainder == expected, "\(action)")
        }
    }

    @Test("Swift division reports a reached left operand failure first")
    func firstOperandFailure() throws {
        var machine = try GeneratedArithmeticFailureOrderModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.send(.compute)
        }
        #expect(machine.snapshot == before)
    }
}
