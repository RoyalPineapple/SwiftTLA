import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

/// One input: `advance` counts once.
@TLAModel
struct ActorCounter {
    private(set) var count: Int = 0

    @Action mutating func advance() throws {
        try #when(count < 1)
        count += 1
    }
}

/// A process with one turn: `advance` counts once, then the process finishes. Its turn is an inside step, which
/// the actor takes during startup.
@TLAModel
struct StartingCounter {
    private(set) var count: Int = 0

    // An input, so that the model has an actor.
    @Action mutating func reset() throws {
        try #when(count == 1)
        count = 1
    }

    @Process private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(count < 1)
        count += 1
    }
}

@Suite("Generated actor")
struct GeneratedActorTests {
    @Test("A generated machine creates and executes its typed actor")
    func typedActionCommitsTypedState() async throws {
        let actor = try await ActorCounter.Actor()
        let transitionBefore = await actor.state
        try await actor.send(.advance)
        let transitionAfter = await actor.state
        #expect(transitionBefore == .init(count: 0))
        #expect(transitionAfter == .init(count: 1))
    }

    @Test("A disabled typed action leaves the actor state unchanged")
    func typedRejectionPreservesState() async throws {
        let actor = try await ActorCounter.Actor()
        try await actor.send(.advance)

        await #expect(throws: GeneratedMachineError.self) {
            try await actor.send(.advance)
        }
        #expect(await actor.state == .init(count: 1))
    }

    @Test("A typed initial state is preserved")
    func typedInitialStateIsPreserved() async throws {
        let actor = try await ActorCounter.Actor(.init(count: 0))

        #expect(await actor.state == .init(count: 0))
        #expect(try await actor.isEnabled(.advance))
    }

    @Test("The actor runs a process's turns during startup, before it is returned")
    func startupRunsProcessTurns() async throws {
        let actor = try await StartingCounter.Actor()
        let state = await actor.state
        #expect(state.count == 1)
        #expect(state.position == .finished)
    }
}
