import Testing
@testable import SwiftTLA

struct ActorInputBoundaryTests {
    @Test func processTurnsRemainInternalToTheActor() async throws {
        typealias Machine = StartupWriter.Machine
        var machine = try Machine.makeMachine()
        let acceptsInput = try machine._acceptsArguments(.writerStarted)
        let acceptsTurn = try machine._acceptsArguments(.ask)
        #expect(acceptsInput)
        #expect(!acceptsTurn)
        // Explicit checker/replay steps continue to expose the internal turns.
        try machine.step(.ask)
        try machine.step(.prepare)
        #expect(machine.state.asked && machine.state.ready && !machine.state.started)

        let actor = try await Machine.Actor { _, _, _ in }
        let afterStartup = await actor.state
        #expect(afterStartup == machine.state)
        let internalTurns: [Machine.Action] = [.ask, .prepare, .Terminating]
        for turn in internalTurns {
            await #expect(throws: MachineActorError.outOfDomain) {
                try await actor.send(turn)
            }
            let afterRefusal = await actor.state
            #expect(afterRefusal == afterStartup)
        }

        try await actor.send(.writerStarted)
        let afterInput = await actor.state
        #expect(afterInput.asked && afterInput.ready && afterInput.started)
    }
}
