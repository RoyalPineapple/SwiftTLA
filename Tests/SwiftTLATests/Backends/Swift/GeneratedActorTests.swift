import CompilerFixtures
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

@TLAModel(.fixture)
private enum ActorCounter {
    private enum Process: String, FiniteTLAValueDomain {
        case only

        static var defaultValue: Self { .only }
        static let finiteValues: [Self] = [.only]
    }

    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActorCounter") { state in
            Algorithm("actorCounter", label: "ActorCounter") {
                Each(Process.all) { _ in
                    Do(Action.advance, when: state.count < 1) {
                        Assign(state.count, to: state.count + 1)
                        Stop()
                    }
                }
            }
        }
    }
}

@Suite("Generated actor")
struct GeneratedActorTests {
    @Test("A generated machine creates and executes its typed actor")
    func typedActionCommitsTypedState() async throws {
        let actor = try ActorCounter.Machine.Actor()
        let transitionBefore = await actor.state
        try await actor.send(.advance)
        let transitionAfter = await actor.state
        #expect(transitionBefore == .init(count: 0))
        #expect(transitionAfter == .init(count: 1))
    }

    @Test("A disabled typed action leaves the actor state unchanged")
    func typedRejectionPreservesState() async throws {
        let actor = try ActorCounter.Machine.Actor()
        try await actor.send(.advance)

        await #expect(throws: GeneratedMachineError.self) {
            try await actor.send(.advance)
        }
        #expect(await actor.state == .init(count: 1))
    }

    @Test("A typed initial state is preserved")
    func typedInitialStateIsPreserved() async throws {
        let actor = try ActorCounter.Machine.Actor(.init(count: 0))

        #expect(await actor.state == .init(count: 0))
        #expect(try await actor.isEnabled(.advance))
    }
}
