import SwiftTLA
import Testing

struct SwiftHelperArgumentTests {
    @Test("Swift helper arguments force the first reached failure even when its parameter is unused")
    func eagerlyEvaluatesArgumentsInOrder() throws {
        for action: SwiftHelperArgumentsModel.Action in [.competingFailures, .unusedFailure] {
            var machine = try SwiftHelperArgumentsModel.Machine.makeMachine()
            let before = machine.snapshot
            #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
                try machine.send(action)
            }
            #expect(machine.snapshot == before)
        }
    }

    @Test("A skipped helper call never evaluates arguments and a total call succeeds")
    func evaluatesOnlyReachedCalls() throws {
        for action: SwiftHelperArgumentsModel.Action in [.success, .skipped] {
            var machine = try SwiftHelperArgumentsModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.result == 7)
        }
    }
}
