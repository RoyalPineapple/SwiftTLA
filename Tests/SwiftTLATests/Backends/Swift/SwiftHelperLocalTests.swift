import SwiftTLA
import Testing

struct SwiftHelperLocalTests {
    @Test("A skipped helper call stays lazy, and a valid Swift local succeeds")
    func preservesSkippedLocalEvaluation() throws {
        for action: SwiftHelperLocalsModel.Action in [.skipped, .success] {
            var machine = try SwiftHelperLocalsModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.result == 7)
        }
    }

    @Test("Pinned TLC observes the evaluation failure in a reached Swift local initializer",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredLocalFailure() throws {
        let bundle = try CheckedTurn(machine: SwiftHelperLocalsModel.Machine.self, in: "SwiftHelperLocalFixtures.swift").bundle
        let (outcome, output) = try pinnedTLCRun(bundle: bundle, id: "swift-helper-local-failure")
        #expect(outcome == .safetyViolation, "\(output)")
        #expect(output.contains("Invariant eager_defined is violated"), "\(output)")
    }
}
