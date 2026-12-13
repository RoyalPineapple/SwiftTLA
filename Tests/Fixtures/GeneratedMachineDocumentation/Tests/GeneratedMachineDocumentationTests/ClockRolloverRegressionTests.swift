import GeneratedMachineDocumentation
import SwiftTLA
import Testing

struct ClockRolloverRegressionTests {
    @Test("the minimized midnight regression runs through public send")
    func midnightRollover() throws {
        // Keep the witness's typed start and action in the test after repairing the transition.
        // This regression can run without exploring the clock or rebuilding a counterexample.
        var clock = try ClockModel.Machine.makeMachine(.init(hour: 23, minute: 59, second: 59))
        let expected = try ClockModel.Machine.makeMachine(.init(hour: 0, minute: 0, second: 0))
        try clock.send(.tick)

        #expect(clock.snapshot == expected.snapshot)
        #expect(try clock.violatedInvariants(checking: [.validTime], atLevel: 2).isEmpty)
    }
}
