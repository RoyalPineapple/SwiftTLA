import Testing
@testable import SwiftTLA

struct ProcessInputBoundaryTests {
    @Test func processTurnsAndTerminationRemainReplayableButAreNotInputs() throws {
        typealias Machine = SoloWorker.Machine
        let start = try Machine.makeMachine()
        #expect(try Machine._systemFormalCall(for: .post) == FormalActionCall(name: "post", arguments: []))
        let outcomes = try start._liveInputOutcomes(.post)
        try #require(outcomes.count == 1)
        let posted = try #require(outcomes.first?.machine)
        #expect(posted.state.posted == 1)
        #expect(!posted.state.done)

        let internalActions: [Machine.Action] = [.finish, .Terminating]
        for action in internalActions {
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "\(action) is a step inside the model, not an input")) {
                _ = try Machine._systemFormalCall(for: action)
            }
        }
        #expect(try posted.isEnabled(.finish))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "finish is a step inside the model, not an input")) {
            _ = try posted._liveInputOutcomes(.finish)
        }

        let inside = try posted._liveInsideOutcomes(1)
        try #require(inside.count == 1)
        let completed = try #require(inside.first?.machine)
        var replay = start
        try replay.step(.post)
        #expect(replay.snapshot == posted.snapshot)
        try replay.step(.finish)
        #expect(replay.snapshot == completed.snapshot)
        #expect(replay.state.done)
        #expect(try replay.isEnabled(.Terminating))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Terminating is a step inside the model, not an input")) {
            _ = try replay._liveInputOutcomes(.Terminating)
        }

        let finished = replay.snapshot
        #expect(try replay.formalCall(for: .Terminating) == FormalActionCall(name: "Terminating", arguments: []))
        #expect(try replay.successor(for: .Terminating, matching: finished)?.snapshot == finished)
        try replay.step(.Terminating)
        #expect(replay.snapshot == finished)
    }
}
