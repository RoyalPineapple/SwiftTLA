@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct CounterexampleTransitionsTests {
    private typealias Machine = BranchingControl.Machine

    @Test("An empty witness and a single initial snapshot have no transitions")
    func initialSnapshotIsSeparate() throws {
        let start = try Machine.makeMachine()
        let empty = witness(from: start, trace: [])
        #expect(empty.transitions.isEmpty)
        #expect(empty.transitions.initialSnapshot == nil)
        let singleton = witness(from: start, trace: [(nil, start.snapshot)])
        #expect(singleton.transitions.isEmpty)
        #expect(singleton.transitions.initialSnapshot == start.snapshot)
    }

    @Test("Transition traversal keeps malformed arrivals at their original indices")
    func malformedTracesStillFailAtTheOriginalStep() throws {
        let start = try Machine.makeMachine()
        let empty = witness(from: start, trace: [])
        let invalidInitial = witness(from: start, trace: [(.enter, start.snapshot)])
        let missingAction = witness(from: start, trace: [(nil, start.snapshot), (nil, start.snapshot)])
        let transition = try #require(missingAction.transitions.first)
        #expect(transition.id == 1)
        #expect(transition.action == nil)
        #expect(transition.before == start.snapshot && transition.after == start.snapshot)

        for (fixture, rejectedStep) in [(empty, 0), (invalidInitial, 0), (missingAction, 1)] {
            do {
                _ = try fixture.replay(from: start)
                Issue.record("Expected public replay to reject a malformed trace")
            } catch CounterexampleReplayError.malformedTrace(let index) {
                #expect(index == rejectedStep)
            }

            do {
                _ = try start.replay(fixture)
                Issue.record("Expected successor-matching replay to reject a malformed trace")
            } catch ExplorationError.replayMismatch(let index) {
                #expect(index == rejectedStep)
            }
        }
    }

    @Test("Repeated equal transitions keep witness-local arrival indices")
    func equalOccurrencesKeepDistinctIndices() throws {
        let start = try Machine.makeMachine()
        let fixture = witness(from: start, trace: [(nil, start.snapshot), (.enter, start.snapshot), (.enter, start.snapshot)])
        let transitions = fixture.transitions
        #expect(transitions.count == 2)
        let first = transitions.startIndex
        let second = transitions.index(first, offsetBy: 1)
        #expect(transitions.distance(from: first, to: transitions.endIndex) == 2)
        #expect(transitions[second].before == transitions[first].before)
        #expect(transitions[second].after == transitions[first].after)
        #expect(transitions[second].action == transitions[first].action)
        #expect(transitions[second].sourceLocation == nil)
        #expect(transitions.map(\.id) == [1, 2])
        #expect(transitions.reversed().map(\.id) == [2, 1])
        #expect(transitions[second...].map(\.id) == [2])
    }

    @Test("A checking witness retains hidden control and does not resolve ambiguous public dispatch")
    func checkingPathKeepsCompleteSnapshots() throws {
        let start = try Machine.makeMachine()
        guard case .counterexample(let witness) = try start.check(
            properties: [.AtMostOne], checkDeadlock: false, maximumStates: 10
        ) else {
            Issue.record("Expected the value-two checking witness")
            return
        }
        let transitions = witness.transitions
        try #require(transitions.count == 2)
        let enter = transitions[1]
        let choose = transitions[2]
        #expect(enter.before.state == enter.after.state)
        #expect(enter.before != enter.after)
        #expect(enter.after == choose.before)
        #expect(choose.action == .choose)
        #expect(choose.sourceLocation == nil)
        #expect(choose.after == witness.trace[2].state)
        #expect(try start.replay(witness).snapshot == choose.after)
        do {
            _ = try witness.replay(from: start)
            Issue.record("Expected public dispatch to refuse an ambiguous action")
        } catch CounterexampleReplayError.ambiguousAction(step: 2) {}
    }

    @Test("The view retains the recorded arm and coalesced checking yields")
    func recordedSourceAndYieldsMatchReplay() throws {
        let start = try ConstrainedReplayCounter.Machine.makeMachine()
        let report = try start.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected a checked arrival at value three")
            return
        }
        let step = try #require(witness.transitions.last)
        let replay = try witness.replay(from: start) { machine, action in try machine.send(action) }
        #expect(step.action == .finish)
        #expect(step.id == 2)
        #expect(step.recordedYields.map(\.retained) == [true, false])
        #expect(step.recordedYields == replay.yields(at: step.id))
        #expect(step.hasCompleteYieldEvidence == replay.hasCompleteYieldEvidence(at: step.id))
        let arm = try #require(step.recordedYields.first?.arm)
        #expect(step.sourceLocation == witness.branch(at: step.id))
        #expect(step.sourceLocation == ConstrainedReplayCounter.Machine.authoredBranchLocations[arm])
    }

    private func witness(from machine: Machine, trace: [(action: Machine.Action?, state: Machine.Snapshot)])
        -> SafetyCounterexample<Machine> {
        SafetyCounterexample(violations: [], trace: trace, checking: .init(properties: []), configurationSource: machine)
    }
}
