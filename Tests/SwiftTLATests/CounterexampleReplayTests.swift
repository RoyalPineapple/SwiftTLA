import Testing
@testable import SwiftTLA
import SwiftTLAMacros

struct CounterexampleReplayTests {
    private typealias Machine = PublicReplayCounter.Machine

    @Test("public replay checks every complete snapshot and retains coalesced authored yields")
    func replaysRecordedCounterexample() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        let witness = try counterexample(from: start)
        #expect(witness.trace.map(\.action) == [nil, .enter, .advance, .advance])

        var actions: [Machine.Action] = []
        let replay = try witness.replay(from: start, sending: { machine, action in
            try machine.send(action)
            actions.append(action)
        })
        #expect(actions == [.enter, .advance, .advance])
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(replay.machine.state.value == 2)
        #expect(start.state.value == 0)
        #expect(witness.violations == [.invariant(.Safe)])
        #expect(replay.yields(at: 0).isEmpty)
        for index in 2...3 {
            let yields = replay.yields(at: index)
            #expect(yields.map(\.retained) == [true, false])
            let retained = try #require(yields.first?.arm)
            let coalesced = try #require(yields.last?.arm)
            #expect(retained != coalesced)
            #expect(Machine.authoredBranchLocations[retained] == witness.branch(at: index))
            #expect(Machine.authoredBranchLocations[retained] != Machine.authoredBranchLocations[coalesced])
        }
    }

    @Test("replay rejects crossed starts and configuration changes even when public state agrees")
    func rejectsCrossedStartAndConfiguration() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        let witness = try counterexample(from: start)
        var entered = start
        try entered.send(.enter)
        #expect(entered.state == start.state)
        #expect(entered.snapshot != start.snapshot)
        do {
            _ = try witness.replay(from: entered, sending: { try $0.send($1) })
            Issue.record("Expected the different starting control location to be rejected")
        } catch CounterexampleReplayError.snapshotMismatch(step: 0) {}

        var otherConfiguration = try Machine.makeMachine(configuration: .init(route: 1))
        #expect(otherConfiguration.snapshot == start.snapshot)
        do {
            _ = try witness.replay(from: otherConfiguration, sending: { try $0.send($1) })
            Issue.record("Expected the different starting configuration to be rejected")
        } catch CounterexampleReplayError.configurationMismatch(step: 0) {}

        try otherConfiguration.send(.enter)
        #expect(otherConfiguration.snapshot == entered.snapshot)
        do {
            _ = try witness.replay(from: start, sending: { machine, action in
                try machine.send(action)
                machine = otherConfiguration
            })
            Issue.record("Expected the substituted configuration to be rejected after the first send")
        } catch CounterexampleReplayError.configurationMismatch(step: 1) {}
    }

    @Test("public send explains why it cannot choose between distinct hidden destinations")
    func rejectsPublicAmbiguity() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 2))
        let witness = try counterexample(from: start)
        #expect(try start.replay(witness).snapshot == witness.trace.last?.state)
        do {
            _ = try witness.replay(from: start, sending: { try $0.send($1) })
            Issue.record("Expected public send to reject the ambiguous advance")
        } catch CounterexampleReplayError.ambiguousAction(step: 2) {}
    }

    @Test("a coalesced branch cannot replace the retained branch in a witness")
    func rejectsCrossedEqualYield() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        var witness = try counterexample(from: start)
        let replay = try witness.replay(from: start, sending: { try $0.send($1) })
        let coalesced = try #require(replay.yields(at: 2).last?.arm)
        witness.branchIDs[2] = coalesced
        do {
            _ = try witness.replay(from: start, sending: { try $0.send($1) })
            Issue.record("Expected the different authored arm to be rejected despite equal snapshots")
        } catch CounterexampleReplayError.branchEvidenceMismatch(step: 2) {}
    }

    private func counterexample(from machine: Machine) throws -> SafetyCounterexample<Machine> {
        let report = try machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10)
        let witness: SafetyCounterexample<Machine>? = switch report.outcome {
        case .counterexample(let value): value
        default: nil
        }
        return try #require(witness)
    }
}

@TLAModel
private enum PublicReplayCounter {
    struct Configuration {
        @TLADomain(Set<Int>([0, 1, 2])) let route: Int
    }

    struct State { var value: Int }
    enum Action: String, CaseIterable, Sendable { case enter, advance, alternate }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope, value: .value(0))
            Algorithm("advanceValue") {
                Do(Action.enter) { Goto(Action.advance) }
                Do(Action.advance) {
                    Either {
                        When(state.value < 2) {
                            state.value += 1
                            Goto(Action.advance)
                        }
                        When(state.value < 2) {
                            Guard(config.route != 1)
                            state.value += 1
                            If(config.route == 2) { Goto(Action.alternate) } else: { Goto(Action.advance) }
                        }
                    }
                }
                Do(Action.alternate) { Goto(Action.advance) }
            }
            Invariant("Safe") { state.value < 2 }
        }
    }
}
