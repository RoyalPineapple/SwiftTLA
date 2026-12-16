import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros
import Testing

struct StatefulBranchWitnessTests {
    @Test("The invariant witness retains the arm reached with the exploration's checking registers")
    func keepsObservedArmAfterActionConstraintWritesRegister() throws {
        typealias Machine = StatefulBranchModel.Machine
        let start = try Machine.makeMachine()
        let report = try start.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 3)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected the finish action to violate Safe")
            return
        }

        #expect(report.coverage.context.traversal?.checkingContextAccess.readsRegisters == true)
        #expect(report.description.contains("Observed traversal path"))
        #expect(witness.violations == [.invariant(.Safe)])
        #expect(witness.trace.map(\.action) == [nil, .prepare, .finish])
        #expect(witness.trace.map(\.state.state.phase) == [0, 1, 2])
        let arms = Machine.authoredBranchLocations.values.sorted { $0.line < $1.line }
        try #require(arms.count == 2)
        #expect(witness.branch(at: 1) == nil)
        #expect(witness.branch(at: 2) == arms[1])

        do {
            _ = try witness.replay(from: start)
            Issue.record("Public send cannot evaluate a checking-register guard")
        } catch CounterexampleReplayError.sendFailed(let step, let reason) {
            #expect(step == 2)
            #expect(reason as? NativeMachineEvaluationError == .checkingContextRequired)
        }

        let replay = try witness.replay(from: start) { machine, action in
            if action == .prepare {
                try machine.send(action)
                return
            }
            var fresh = CheckingContext(registers: try machine.initialCheckingRegisters())
            fresh.startRecordingBranchYields()
            let successors = try machine.successors(for: action, checking: &fresh)
            try #require(successors.count == 1)
            machine = try #require(successors.first)
            let freshYields = fresh.finishRecordingBranchYields()
            let freshArm = try #require(freshYields.first?.arm)
            #expect(freshYields == [.init(arm: freshArm, retained: true)])
            #expect(Machine.authoredBranchLocations[freshArm] == arms[0])
        }
        #expect(replay.dispatch == .callerSupplied)
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(replay.hasCompleteYieldEvidence(at: 2))
        let originalArm = try #require(replay.yields(at: 2).first?.arm)
        #expect(replay.yields(at: 2) == [.init(arm: originalArm, retained: true)])
        #expect(Machine.authoredBranchLocations[originalArm] == arms[1])
    }
}

@TLAModel(.fixture)
private enum StatefulBranchModel {
    @_FixtureState struct State {
        var phase: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case prepare, finish
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state, checkingScope in
            let prepared = checkingScope.checkingRegister(as: Bool.self, initial: false)
            Do(Action.prepare, when: state.phase == 0) {
                state.phase.set(1)
            }
            Do(Action.finish, when: state.phase == 1) {
                Either {
                    When(prepared == false) { state.phase.set(2) }
                    When(prepared == true) { state.phase.set(2) }
                }
            }
            ActionConstraint(on: state.phase) { _, after in prepared.set(after >= 1) }
            Invariant("Safe") { state.phase < 2 }
        }
    }
}
