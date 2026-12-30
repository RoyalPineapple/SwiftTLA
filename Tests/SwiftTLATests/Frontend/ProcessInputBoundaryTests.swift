import Testing
@testable import SwiftTLA

struct ProcessInputBoundaryTests {
    @Test func processTurnsAndTerminationRemainReplayableButAreNotInputs() throws {
        typealias Machine = SoloWorker
        let start = try Machine(configuredWith: .init())
        #expect(try Machine._systemFormalCall(for: .post) == FormalActionCall(name: "post", arguments: []))
        var live = start
        var schedule = _TurnOrder()
        var steps: [Machine] = []
        try MachineRun.run(&live, input: .post, schedule: &schedule, everyStep: true) { _, step in
            steps.append(step)
        }
        try #require(schedule.execution.inputCommitted && schedule.execution.committed == 1 && steps.count == 2)
        var posted = steps[0]
        let completed = steps[1]
        #expect(live.snapshot == completed.snapshot)
        #expect(posted.posted == 1)
        #expect(!posted.done)

        let internalActions: [Machine.Action] = [.finish, .Terminating]
        for action in internalActions {
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "\(action) is a step inside the model, not an input")) {
                _ = try Machine._systemFormalCall(for: action)
            }
        }
        #expect(try posted.isEnabled(.finish))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "finish is a step inside the model, not an input")) {
            try posted.send(.finish)
        }

        #expect(posted.snapshot == steps[0].snapshot)
        var replay = start
        try replay.step(.post)
        #expect(replay.snapshot == posted.snapshot)
        try replay.step(.finish)
        #expect(replay.snapshot == completed.snapshot)
        #expect(replay.done)
        #expect(try replay.isEnabled(.Terminating))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Terminating is a step inside the model, not an input")) {
            try replay.send(.Terminating)
        }

        #expect(replay.snapshot == completed.snapshot)
        let finished = replay.snapshot
        #expect(try replay.formalCall(for: .Terminating) == FormalActionCall(name: "Terminating", arguments: []))
        #expect(try replay.successor(for: .Terminating, matching: finished)?.snapshot == finished)
        try replay.step(.Terminating)
        #expect(replay.snapshot == finished)
    }
}
