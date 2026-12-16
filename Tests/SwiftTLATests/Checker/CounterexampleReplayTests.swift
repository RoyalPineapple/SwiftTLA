import CompilerFixtures
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

struct CounterexampleReplayTests {
    private typealias Machine = PublicReplayCounter.Machine

    @Test("only machines with generated dispatch provide public replay")
    func onlyMachinesWithDispatchCanReplayBySending() throws {
        var actionable = try Machine.makeMachine(.init(value: 0), configuration: .init(route: 0))
        let initialSnapshot = actionable.snapshot
        try actionable.send(.enter)
        #expect(actionable.snapshot != initialSnapshot)

        let actionless: Any = try FiniteSetInitialStateModel.Machine.makeMachine(.init(value: 2))
        #expect((actionable as Any) is any PublicDispatchMachine)
        #expect(!(actionless is any PublicDispatchMachine))
    }

    @Test("public replay checks every complete snapshot and retains coalesced authored yields")
    func replaysRecordedCounterexample() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        let report = try start.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10)
        let witness = try counterexample(in: report)
        try #require(witness.trace.map(\.action) == [nil, .enter, .advance, .advance])
        #expect(witness.trace[0].state.state == witness.trace[1].state.state)
        #expect(witness.trace[0].state != witness.trace[1].state)
        let visible = start.describeForReport(witness.trace[0].state)
        #expect(start.describeForReport(witness.trace[1].state) == visible)
        #expect(report.description.contains("From \(visible) [snapshot 0]"))
        #expect(report.description.contains(".enter → \(visible) [snapshot 1]"))

        let replay = try witness.replay(from: start)
        #expect(replay.dispatch == .publicSend)
        let publicEvidence = try #require(replay.publicSendEvidence)
        #expect(publicEvidence.machine.snapshot == witness.trace.last?.state)
        #expect(publicEvidence.stepCount == 3)
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(replay.machine.state.value == 2)
        #expect(start.state.value == 0)
        #expect(witness.violations == [.invariant(.Safe)])
        #expect(replay.yields(at: 0).isEmpty)
        #expect(!replay.hasCompleteYieldEvidence(at: 0))
        #expect(replay.hasCompleteYieldEvidence(at: 2))
        #expect(!replay.hasCompleteYieldEvidence(at: 3))
        #expect(replay.yields(at: 2).map(\.retained) == [true, false])
        let coalesced = try #require(replay.yields(at: 2).last?.arm)
        for index in 2...3 {
            let yields = replay.yields(at: index)
            let retained = try #require(yields.first(where: \.retained)?.arm)
            #expect(retained != coalesced)
            #expect(Machine.authoredBranchLocations[retained] == witness.branch(at: index))
            #expect(Machine.authoredBranchLocations[retained] != Machine.authoredBranchLocations[coalesced])
        }
    }

    @Test("replay stops at the first incorrect control position even when public fields match")
    func stopsAtFirstDivergentSnapshot() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        let witness = try counterexample(from: start)
        try #require(witness.trace.map(\.action) == [nil, .enter, .advance, .advance])
        #expect(start.state == witness.trace[1].state.state)
        #expect(start.snapshot != witness.trace[1].state)
        var attempted: [Machine.Action] = []
        do {
            _ = try witness.replay(from: start) { _, action in attempted.append(action) }
            Issue.record("Expected replay to reject staying at the initial control position")
        } catch CounterexampleReplayError.snapshotMismatch(step: 1) {}
        #expect(attempted == [.enter])
    }

    enum TraceCorruption: CaseIterable, Equatable, Sendable {
        case action
        case predecessor
    }

    @Test("public and graph replay reject a corrupted trace at the first spliced step",
          arguments: TraceCorruption.allCases)
    func rejectsSplicedTrace(_ corruption: TraceCorruption) throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        let witness = try counterexample(from: start)
        try #require(witness.trace.map(\.action) == [nil, .enter, .advance, .advance])
        let end = try #require(witness.trace.last).state
        try #require(try witness.replay(from: start).machine.snapshot == end)
        try #require(try start.replay(witness).snapshot == end)

        var trace = witness.trace
        switch corruption {
        case .action:
            trace[2].action = .alternate
        case .predecessor:
            trace[2].state = end
        }
        let spliced = SafetyCounterexample(violations: witness.violations, trace: trace,
            checking: witness.checking, admission: witness.admission, configurationSource: witness.configurationSource,
            branchIDs: witness.branchIDs, locations: witness.locations, branchEvidence: witness.branchEvidence)

        do {
            _ = try spliced.replay(from: start)
            Issue.record("Expected public send to reject the spliced trace")
        } catch CounterexampleReplayError.disabledAction(step: 2) {
            #expect(corruption == .action, "The unchanged action should still be enabled")
        } catch CounterexampleReplayError.snapshotMismatch(step: 2) {
            #expect(corruption == .predecessor, "The substituted action should be disabled")
        }
        do {
            _ = try start.replay(spliced)
            Issue.record("Expected graph replay to reject the spliced trace")
        } catch ExplorationError.replayMismatch(step: 2) {}
    }

    @Test("public replay carries checked yields after the action constraint rejects an earlier probe")
    func replaysAfterStatefulActionConstraint() throws {
        typealias Constrained = ConstrainedReplayCounter.Machine
        let start = try Constrained.makeMachine()
        let report = try start.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
        let witness = try counterexample(in: report)
        #expect(witness.trace.map(\.action) == [nil, .advance, .finish])
        #expect(witness.trace.map { $0.state.state.value } == [0, 2, 3])
        #expect(witness.violations == [.invariant(.Safe)])

        var checking = CheckingContext(registers: try start.initialCheckingRegisters())
        let first = try #require(try start.successors(for: .advance, checking: &checking).first)
        #expect(try !start.satisfiesActionConstraint(to: first, checking: &checking))
        #expect(checking.registers.inspections == 1)

        var sent: [Constrained.Action] = []
        let replay = try witness.replay(from: start) { machine, action in
            try machine.send(action)
            sent.append(action)
        }
        #expect(replay.dispatch == .callerSupplied)
        #expect(replay.publicSendEvidence == nil)
        #expect(sent == [.advance, .finish])
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(replay.hasCompleteYieldEvidence(at: 2))
        let yields = replay.yields(at: 2)
        #expect(yields.map(\.retained) == [true, false])
        let retained = try #require(yields.first?.arm)
        let coalesced = try #require(yields.last?.arm)
        #expect(retained != coalesced)
        #expect(Constrained.authoredBranchLocations[retained] == witness.branch(at: 2))
    }

    @Test("a callback installing predicted snapshots cannot claim public dispatch")
    func snapshotInstallingCallbackIsCallerSupplied() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        let witness = try counterexample(from: start)
        var afterEnter = start
        try afterEnter.send(.enter)
        var afterFirstAdvance = afterEnter
        try afterFirstAdvance.send(.advance)
        var afterSecondAdvance = afterFirstAdvance
        try afterSecondAdvance.send(.advance)
        var snapshots = [afterEnter, afterFirstAdvance, afterSecondAdvance].makeIterator()

        let replay = try witness.replay(from: start) { machine, _ in
            let next = snapshots.next()
            machine = try #require(next)
        }
        #expect(replay.dispatch == .callerSupplied)
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(snapshots.next() == nil)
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

        var entered = start
        try entered.send(.enter)
        let alternatives = try entered.successors(for: .advance)
        #expect(alternatives.map(\.state.value) == [1, 1])
        #expect(Set(alternatives.map(\.snapshot)).count == 2)
        #expect(try alternatives.map { try $0.enabledActions() } == [[.advance], [.alternate]])

        var steps = witness.transitions.makeIterator()
        let graphReplay = try witness.replay(from: start) { machine, action in
            let next = steps.next()
            let step = try #require(next)
            machine = try #require(try machine.successor(for: action, matching: step.after))
        }
        #expect(graphReplay.dispatch == .callerSupplied)
        #expect(graphReplay.machine.snapshot == witness.trace.last?.state)

        do {
            _ = try witness.replay(from: start)
            Issue.record("Expected public send to reject the ambiguous advance")
        } catch CounterexampleReplayError.ambiguousAction(step: 2) {}
    }

    @Test("a coalesced branch cannot replace the retained branch in a witness")
    func rejectsCrossedEqualYield() throws {
        let start = try Machine.makeMachine(configuration: .init(route: 0))
        var witness = try counterexample(from: start)
        let replay = try witness.replay(from: start)
        let coalesced = try #require(replay.yields(at: 2).last?.arm)
        witness.branchIDs[2] = coalesced
        do {
            _ = try witness.replay(from: start)
            Issue.record("Expected the different authored arm to be rejected despite equal snapshots")
        } catch CounterexampleReplayError.branchEvidenceMismatch(step: 2) {}
    }

    private func counterexample(from machine: Machine) throws -> SafetyCounterexample<Machine> {
        try counterexample(in: machine.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 10))
    }

    private func counterexample<M: StateMachine>(in report: CheckReport<M>) throws -> SafetyCounterexample<M> {
        let witness: SafetyCounterexample<M>? = switch report.outcome {
        case .counterexample(let value): value
        default: nil
        }
        return try #require(witness)
    }
}

@TLAModel(.fixture)
private enum PublicReplayCounter {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Int>([0, 1, 2])) let route: Int
    }

    @_FixtureState struct State { var value: Int }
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
