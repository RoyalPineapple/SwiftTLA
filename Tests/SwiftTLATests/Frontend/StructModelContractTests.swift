import Testing
@testable import SwiftTLA

/// A model written as one Swift struct means what the authored-State form means: stored `var`s are the state,
/// `let`s without a value the configuration, `@Action` methods the steps, `@Invariant` properties the invariants.
@Suite("A struct model's properties and methods are its state, configuration, actions and invariants")
struct StructModelContractTests {
    @Test("the struct handshake reaches the hand-counted 4 states and runs its actions by name")
    func handshake() throws {
        var machine = try StructHandshake.Machine.makeMachine()
        try machine.send(.produce)
        #expect(machine.state.p == 1 && machine.state.c == 0)
        try machine.send(.consume)
        #expect(machine.state.p == 1 && machine.state.c == 1)
        let graph = try StructHandshake.Machine.ValidationScenario.run(
            "handshake", checking: Set(StructHandshake.Machine.Property.allCases)).explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty, "\(graph.safetyViolations)")
        #expect(graph.transitions.count == 4)
    }

    @Test("configuration, parameter domains and oneOf reach the hand-counted 9 states")
    func tokens() throws {
        let graph = try StructTokens.Machine.ValidationScenario.run("tokens",
            configuration: .init(limit: 2), checking: Set(StructTokens.Machine.Property.allCases)).explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty, "\(graph.safetyViolations)")
        #expect(graph.transitions.count == 9)
    }

    @Test("a domain read from the configuration through a computed property reaches the hand-counted 4 states")
    func ballots() throws {
        let graph = try StructBallots.Machine.ValidationScenario.run("ballots",
            configuration: .init(maxBallot: 3), checking: Set(StructBallots.Machine.Property.allCases))
            .explore(maximumStates: 100)
        #expect(graph.safetyViolations.isEmpty, "\(graph.safetyViolations)")
        #expect(graph.transitions.count == 4)
    }
}
