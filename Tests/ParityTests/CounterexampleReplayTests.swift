import Foundation
import SwiftTLA
import Testing
import UpstreamParity

struct CounterexampleReplayTests {
    private typealias Probe = CounterexampleReplayProbe

    private func data(_ nodes: [Probe.Snapshot], actions: [Probe.Action]) throws -> Data {
        let states: [[Any]] = nodes.enumerated().map { index, node in [index + 1, ["node": node.rawValue]] }
        let moves: [[Any]] = actions.enumerated().map { index, action in
            [states[index], ["name": action.rawValue], states[index + 1]]
        }
        let document: [String: Any] = ["vars": ["node"], "counterexample": ["state": states, "action": moves]]
        return try JSONSerialization.data(withJSONObject: document)
    }

    @Test("replay expands the off-witness source and only observes the final outgoing row",
          arguments: [false, true])
    func preservesReachedFrontier(hasOutsideSuccessor: Bool) throws {
        let start = Probe(snapshot: .root, mode: hasOutsideSuccessor ? .outsideSuccessor : .deadlock)
        let trace = try data([.root, .witness, .final], actions: [.fork, .advance])
        let replay = try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
            renderedActions: [], maximumStates: 4, checkingDeadlock: true)
        #expect(replay.trace.steps.map(\.action) == [nil, "fork", "advance"])
        #expect(replay.final.snapshot == .final)
        #expect(replay.finalIsDeadlocked == !hasOutsideSuccessor)
    }

    @Test("a witnessed target is available before its admission spends the budget")
    func defersAdmissionUntilAnotherExpansion() throws {
        let start = Probe(snapshot: .root, mode: .deadlock)
        let trace = try data([.root, .witness], actions: [.fork])
        let replay = try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
            renderedActions: [], maximumStates: 1, checkingDeadlock: false)
        #expect(replay.final.snapshot == .witness)
        #expect(replay.finalIsDeadlocked == nil)

        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
                renderedActions: [], maximumStates: 1, checkingDeadlock: true)
        }
    }

    @Test("An action-excluded sibling spends no replay budget and cannot change the witness registers")
    func excludesSideBranch() throws {
        let start = Probe(snapshot: .root, mode: .constrained)
        let trace = try data([.root, .witness, .final], actions: [.fork, .advance])
        let replay = try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
            renderedActions: [], maximumStates: 3, checkingDeadlock: true)
        #expect(replay.final.snapshot == .final)
        #expect(replay.finalIsDeadlocked == false)
    }

    @Test("An action-excluded arrival can end a safety trace but cannot be expanded")
    func excludesOnlyFromFrontier() throws {
        let start = Probe(snapshot: .root, mode: .constrained)
        let trace = try data([.root, .side], actions: [.fork])
        let replay = try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
            renderedActions: [], maximumStates: 1, checkingDeadlock: false)
        #expect(replay.final.snapshot == .side)
        #expect(throws: TLCTraceError.invalidState(1)) {
            try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
                renderedActions: [], maximumStates: 3, checkingDeadlock: true)
        }
        let forged = try data([.root, .side, .final], actions: [.fork, .advance])
        #expect(throws: TLCTraceError.invalidState(1)) {
            try TLCTraceParser().replayCounterexample(forged, initialMachines: [start],
                renderedActions: [], maximumStates: 3, checkingDeadlock: false)
        }
    }

    @Test("a failure while evaluating a successor row takes precedence over that row's state limit")
    func bulkFailurePrecedesAdmission() throws {
        let start = Probe(snapshot: .root, mode: .failingRow)
        let trace = try data([.root, .side], actions: [.fork])
        #expect(throws: Probe.Failure.rowFailure) {
            try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
                renderedActions: [], maximumStates: 1, checkingDeadlock: false)
        }
    }
}
