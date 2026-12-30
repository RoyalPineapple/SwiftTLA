import Foundation
#if canImport(os)
import os
#else
import Synchronization
#endif
import SwiftTLA
import Testing
import UpstreamParity

private extension CounterexampleReplayProbe {
    var offPathAttempts: Int { attempts.offPath.withLock { $0 } }
}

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
        #expect(start.offPathAttempts == 1)
        let prefix: [Probe.Snapshot] = [.side, .witness, .final]
        #expect(start.issued == (hasOutsideSuccessor ? prefix + [.outside] : prefix))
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

    @Test("An action-excluded sibling spends no replay budget and is never expanded")
    func excludesSideBranch() throws {
        let start = Probe(snapshot: .root, mode: .constrained)
        let trace = try data([.root, .witness, .final], actions: [.fork, .advance])
        let replay = try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
            renderedActions: [], maximumStates: 3, checkingDeadlock: true)
        #expect(replay.final.snapshot == .final)
        #expect(replay.finalIsDeadlocked == false)
        #expect(start.offPathAttempts == 0)
        #expect(start.issued == [.side, .witness, .final, .outside])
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

    @Test("Matching a replay step requires the whole row even when the first target matches")
    func matchingRequiresCompleteRow() throws {
        let start = Probe(snapshot: .root, mode: .failingRow)
        let trace = try data([.root, .side], actions: [.fork])
        #expect(throws: Probe.Failure.rowFailure) {
            try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
                renderedActions: [], maximumStates: 1, checkingDeadlock: false)
        }
        #expect(start.issued == [.side])
    }

    @Test("An intervening expansion admits each occurrence before requesting the next")
    func interveningLimitPrecedesFault() throws {
        let start = Probe(snapshot: .root, mode: .interveningFault)
        let trace = try data([.root, .witness, .final], actions: [.fork, .advance])
        #expect(throws: ExplorationError.stateLimitExceeded(3)) {
            try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
                renderedActions: [], maximumStates: 3, checkingDeadlock: false)
        }
        #expect(start.issued == [.side, .witness, .final])
        let roomy = Probe(snapshot: .root, mode: .interveningFault)
        #expect(throws: Probe.Failure.rowFailure) {
            try TLCTraceParser().replayCounterexample(trace, initialMachines: [roomy],
                renderedActions: [], maximumStates: 4, checkingDeadlock: false)
        }
        #expect(roomy.issued == [.side, .witness, .final])
    }

    @Test("One legal final move settles enabledness without evaluating a faulty sibling")
    func deadlockProbeStopsAtFirstMove() throws {
        let start = Probe(snapshot: .root, mode: .terminalFault)
        let trace = try data([.root, .witness, .final], actions: [.fork, .advance])
        let replay = try TLCTraceParser().replayCounterexample(trace, initialMachines: [start],
            renderedActions: [], maximumStates: 4, checkingDeadlock: true)
        #expect(replay.final.snapshot == .final)
        #expect(replay.finalIsDeadlocked == false)
        #expect(start.offPathAttempts == 1)
        #expect(start.issued == [.side, .witness, .final, .outside])
    }
}
