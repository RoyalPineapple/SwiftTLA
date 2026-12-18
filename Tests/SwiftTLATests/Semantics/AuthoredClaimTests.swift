import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct AuthoredClaimTests {
    @Test("The machine checks an invariant and a reachable claim by reading the author's property")
    func authoredProperties() throws {
        let swift = try compiledFixture(AuthoredClaimCounter.self, in: "AuthoredClaimFixtures.swift")
            .nativeMembers().map(\.description).joined(separator: "\n")
        #expect(swift.contains("_model.`belowThree`"))
        #expect(swift.contains("_model.`reachesTwo`"))
        // An invariant that reads `Checking.level` reads the author's property too, with the level the state was found at.
        let level = try compiledFixture(CheckingLevelInvariantModel.self, in: "CheckingLevelInvariantFixtures.swift")
            .nativeMembers().map(\.description).joined(separator: "\n")
        #expect(level.contains("SwiftTLA._withCheckingLevel(level) { _model.`beforeThirdState` }"))
    }

    @Test("An invariant that calls a private helper holds, then fails after three bumps")
    func helperInvariant() throws {
        var machine = try AuthoredClaimCounter.Machine.makeMachine()
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        #expect(try machine.matchedReachabilityProperties().isEmpty)
        try machine.send(.bump)
        try machine.send(.bump)
        #expect(try machine.violatedInvariants(atLevel: 3).isEmpty)
        #expect(try machine.matchedReachabilityProperties() == [.ReachesTwo])
        try machine.send(.bump)
        #expect(try machine.violatedInvariants(atLevel: 4) == [.BelowThree])

        let result = try ReachabilityGraph.check(initialMachines: [AuthoredClaimCounter.Machine.makeMachine()], maximumStates: 10,
            checking: .init(properties: [.BelowThree], checkDeadlock: false))
        guard case .counterexample(let counterexample) = result else {
            Issue.record("BelowThree must fail at three; found \(result)")
            return
        }
        #expect(counterexample.violations == [.invariant(.BelowThree)])
        #expect(counterexample.trace.map { $0.action } == [nil, .bump, .bump, .bump])
        #expect(counterexample.trace.map { $0.state.state.count } == [0, 1, 2, 3])
    }

    @Test("A claim reads where the process stands")
    func positionInClaims() throws {
        var machine = try AuthoredClaimProcess.Machine.makeMachine()
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        for _ in 0..<3 { try machine.send(.tick) }
        #expect(try machine.violatedInvariants(atLevel: 4) == [.NeverFinished])
        #expect(try machine.matchedReachabilityProperties() == [.Finished])

        let result = try ReachabilityGraph.check(initialMachines: [AuthoredClaimProcess.Machine.makeMachine()], maximumStates: 10,
            checking: .init(properties: [.NeverFinished], checkDeadlock: false))
        guard case .counterexample(let counterexample) = result else {
            Issue.record("NeverFinished must fail once the process finishes; found \(result)")
            return
        }
        #expect(counterexample.trace.map { $0.action } == [nil, .tick, .tick, .tick])
    }
}
