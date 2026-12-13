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

    @Test("Pinned TLC observes the evaluation failure in a reached Swift local initializer",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredLocalFailure() throws {
        let rendered = try compiledFixture(SwiftHelperLocalsModel.self, in: "SwiftHelperLocalFixtures.swift").render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "swift-helper-local-failure")
        #expect(outcome == .safetyViolation, "\(output)")
        #expect(output.contains("Invariant __SwiftTLAEvaluationOK is violated"), "\(output)")
    }

}
