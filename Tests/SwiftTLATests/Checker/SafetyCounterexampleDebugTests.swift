import SwiftTLA
import Testing

struct SafetyCounterexampleDebugTests {
    @Test("Explicit reflection summarizes the recorded arrival without displaying snapshots",
          arguments: [false, true])
    func summarizesRecordedAdmission(excludeAction: Bool) throws {
        typealias Machine = FirstStepBoundary.Machine
        let configuration = try FirstStepBoundary.Configuration(excludeAction: excludeAction)
        let run = Machine.ValidationScenario.run("boundary", configuration: configuration,
            checking: [.AtZero], deadlock: nil)
        let report = try run.checkReport(maximumStates: 2)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected an invariant violation at the first successor.")
            return
        }

        let expected = excludeAction ? "excluded by action constraint" : "excluded by state constraint"
        #expect(String(reflecting: witness)
            == "Safety counterexample (transitions=1, snapshots=2, violations=1, arrival=\(expected))")
        #expect(report.description.split(separator: "\n").contains {
            $0 == "Counterexample arrival · \(expected)"
        })
        #expect(witness.violations == [.invariant(.AtZero)])
        #expect(witness.trace.map(\.state.state.value) == [0, 1])
        let initial = try Machine.makeMachine(configuration: configuration)
        let replay = try witness.replay(from: initial)
        #expect(replay.dispatch == .publicSend)
        #expect(replay.machine.snapshot == witness.trace.last?.state)
    }
}
