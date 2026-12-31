@testable import SwiftTLA
import Testing

/// Assertions that compare a complete binding list consume the raw producer, including stutters.
extension SystemMemberMachine {
    func inputBindings(for action: Action) throws -> [(member: Self, requests: [TransitionEffectObservation])] {
        var result: [(member: Self, requests: [TransitionEffectObservation])] = []
        try visitOutcomes(for: action) { event in
            if case .step(let move) = event { result.append(try move.memberResult()) }
            return true
        }
        return result
    }
}

extension SystemSnapshot {
    func insideStep(_ number: Int) throws -> [MachineStep<Self>] {
        var result: [MachineStep<Self>] = []
        try _visitSystemInside(number, for: nil, resuming: nil, services: nil, room: { true }) { event in
            if case .step(var step) = event {
                step.detach()
                result.append(step)
            }
            return true
        }
        return result
    }
}

extension SystemSnapshot {
    func steps() throws -> [MachineStep<Self>] {
        var result: [MachineStep<Self>] = []
        try visitOutcomes(for: nil) { event in
            if case .step(var step) = event, step.visible {
                step.detach()
                result.append(step)
            }
            return true
        }
        return result
    }
}

extension SystemSnapshot {
    /// Keep a move's effects and receipt together before projecting endpoints.
    /// Unlike successors(), this row includes each equal binding separately.
    func observedTurns() throws -> [(action: Action, machine: Self, outputs: [TransitionEffectObservation], receipt: TurnReceipt)] {
        var row: [(action: Action, machine: Self, outputs: [TransitionEffectObservation], receipt: TurnReceipt)] = []
        _ = try visitVisible(for: nil) { step in
            let receipt = try #require(step.receipt)
            row.append((step.action, step.successor, step.outputs, receipt))
            return true
        }
        return row
    }

    /// The caller has supplied a single enabled move. Take and explain exactly
    /// that binding, including inputs for which no candidate list is needed.
    mutating func takeObserved(_ action: Action) throws -> RecordedTurn {
        var outcomes: [MachineStep<Self>] = []
        try visitLive(action, inputOnly: false) { step in
            outcomes.append(step)
            return true
        }
        try #require(outcomes.count == 1)
        let step = try #require(outcomes.first)
        let recorded = try _recordedTurn(action, from: snapshot, to: step.successor.snapshot, receipt: step.receipt)
        let turn = try #require(recorded)
        self = step.successor
        return turn
    }
}
