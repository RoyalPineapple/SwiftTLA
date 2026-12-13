import SwiftTLA
import Testing

struct SwiftHelperLocalTests {
    @Test("A reached Swift local initializer fails before a helper returns without reading its value")
    func eagerlyEvaluatesReachedLocal() throws {
        var machine = try SwiftHelperLocalsModel.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.send(.eager) }
        #expect(machine.snapshot == before)
    }

    @Test("Formal LET and skipped helper calls stay lazy, and a valid Swift local succeeds")
    func preservesFormalAndSkippedLocalEvaluation() throws {
        for action: SwiftHelperLocalsModel.Action in [.formal, .skipped, .success] {
            var machine = try SwiftHelperLocalsModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.result == 7)
        }
    }
}
