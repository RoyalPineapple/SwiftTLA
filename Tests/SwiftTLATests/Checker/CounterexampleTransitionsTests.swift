@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct CounterexampleTransitionsTests {
    private typealias Machine = BranchingControl

    @Test("An empty witness and a single initial snapshot have no transitions")
    func initialSnapshotIsSeparate() throws {
        let start = try Machine(configuredWith: .init())
        let empty = witness(from: start, trace: [])
        #expect(empty.transitions.isEmpty)
        #expect(empty.transitions.initialSnapshot == nil)
        let singleton = witness(from: start, trace: [(nil, start.snapshot)])
        #expect(singleton.transitions.isEmpty)
        #expect(singleton.transitions.initialSnapshot == start.snapshot)
    }

    @Test("Transition traversal keeps a missing action at its original index")
    func malformedTracesStillFailAtTheOriginalStep() throws {
        let start = try Machine(configuredWith: .init())
        let missingAction = witness(from: start, trace: [(nil, start.snapshot), (nil, start.snapshot)])
        let transition = try #require(missingAction.transitions.first)
        #expect(transition.id == 1)
        #expect(transition.action == nil)
        #expect(transition.before == start.snapshot && transition.after == start.snapshot)
    }

    @Test("Repeated equal transitions keep witness-local arrival indices")
    func equalOccurrencesKeepDistinctIndices() throws {
        let start = try Machine(configuredWith: .init())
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

    @Test("A checking witness retains hidden control")
    func checkingPathKeepsCompleteSnapshots() throws {
        let start = try Machine(configuredWith: .init())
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
        #expect(enter.before.value == enter.after.value)
        #expect(enter.before != enter.after)
        #expect(enter.after == choose.before)
        #expect(choose.action == .choose)
        #expect(choose.sourceLocation == nil)
        #expect(choose.after == witness.trace[2].state)
    }

    @Test("The witness records only the decisive occurrence when two arms reach the same state")
    func recordedSourceAndYields() throws {
        let start = try ConstrainedReplayCounter(configuredWith: .init())
        let report = try start.checkReport(properties: [.Safe], checkDeadlock: false, maximumStates: 4)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected a checked arrival at value three")
            return
        }
        let step = try #require(witness.transitions.last)
        #expect(step.action == .finish)
        #expect(step.id == 2)
        #expect(step.recordedYields == [NativeBranchYield(arm: nil)])
        #expect(step.after.value == 3)
    }

    private func witness(from machine: Machine, trace: [(action: Machine.Action?, state: Machine.Identity)])
        -> SafetyCounterexample<Machine> {
        SafetyCounterexample(violations: [], trace: trace, checking: .init(properties: []), configurationSource: machine)
    }
}
