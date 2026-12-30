@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct SystemInitialProductTests {
    @Test("a system starts from the ordered product of its members' different initial domains")
    func startsFromEveryCombination() throws {
        let left = try TwoInitialChoices.initialMachines().map(\.value)
        let right = try ThreeInitialChoices.initialMachines().map(\.value)
        let expected = left.flatMap { l in right.map { r in [l, r] } }
        let starts = try InitialProductSystem.Interleaving.initialMachines()
        let actual = try starts.map { machine in
            let model = try machine._systemModel()
            return [model.left.value, model.right.value]
        }
        #expect(actual == expected)

        // Keep a non-first child from each domain. An omitted assignment must not
        // be recreated by running the model's declared starts again.
        let chosen = try #require(starts.last)
        let turn = try #require(try chosen._recordedTurn(nil, from: nil, to: chosen.snapshot))
        let replay = try InitialProductSystem.Interleaving.replayStart(in: starts, matching: turn)
        #expect(replay.snapshot == chosen.snapshot)
        do {
            _ = try InitialProductSystem.Interleaving.replayStart(in: Array(starts.dropLast()), matching: turn)
            Issue.record("Replay reintroduced an unchecked initial assignment")
        } catch CounterexampleReplayError.snapshotMismatch(let index) {
            #expect(index == 0)
        }

        let model = try InitialProductSystem.Interleaving.makeMachine()._systemModel()
        #expect(expected.contains([model.left.value, model.right.value]))
    }
}
