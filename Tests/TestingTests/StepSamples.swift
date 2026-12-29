@testable import SwiftTLA
import Testing

/// Assertions that compare a complete binding list consume the raw producer, including stutters.
extension SystemMemberMachine {
    func inputBindings(for action: Action) throws -> [(member: Self, requests: [TransitionEffectObservation])] {
        var result: [(member: Self, requests: [TransitionEffectObservation])] = []
        try _visitSystemInput(action) { event in
            if case .step(let move) = event { result.append(try move.memberResult()) }
            return true
        }
        return result
    }

}

extension SystemWire {
    func receiverBindings(_ models: SystemModels, front: TransitionEffectObservation?) throws -> [SystemBoxStep] {
        var results: [SystemBoxStep] = []
        let queue = SwiftTLA.Mailbox(capacity: 1, pending: front.map { [$0] } ?? [])
        try visitReceiver(models, from: queue, room: LinkSlots.uncountable) { event in
            if case .step(let step, _, _, _) = event { results.append(step) }
        }
        return results
    }
}

extension SystemMachine {
    func insideStep(_ number: Int) throws -> [Step] {
        var result: [Step] = []
        try _visitSystemInside(number, for: nil) { event in
            if case .step(let step) = event {
                result.append(.init(action: step.action, machine: step.successor, outputs: step.outputs, inside: number))
            }
            return true
        }
        return result
    }
}

extension SystemMachine {
    func steps() throws -> [Step] {
        var result: [Step] = []
        try visitOutcomes(for: nil) { event in
            if case .step(let step) = event, step.visible {
                result.append(.init(action: step.action, machine: step.successor, outputs: step.outputs, inside: step.inside))
            }
            return true
        }
        return result
    }
}

extension SystemMachine {
    /// Keep a move's effects and receipt together before projecting endpoints.
    /// Unlike successors(), this row includes each equal binding separately.
    func observedTurns() throws -> [(action: Action, machine: Self, outputs: [TransitionEffectObservation], receipt: TurnReceipt)] {
        var row: [(action: Action, machine: Self, outputs: [TransitionEffectObservation], receipt: TurnReceipt)] = []
        try TurnReceipt.recording(for: Self.self) {
            _ = try visitVisible(for: nil) { step in
                let receipt = try #require(step.receipt)
                row.append((step.action, step.successor, step.outputs, receipt))
                return true
            }
        }
        return row
    }

    /// The caller has supplied a single enabled move. Take and explain exactly
    /// that binding, including inputs for which no candidate list is needed.
    mutating func takeObserved(_ action: Action) throws -> RecordedTurn {
        var outcomes: [MachineStep<Self>] = []
        try TurnReceipt.recording(for: Self.self) {
            try visitLive(action, inputOnly: false, quiet: true) { step in
                outcomes.append(step)
                return true
            }
        }
        try #require(outcomes.count == 1)
        let step = try #require(outcomes.first)
        let recorded = try _recordedTurn(action, from: snapshot, to: step.successor.snapshot, receipt: step.receipt)
        let turn = try #require(recorded)
        self = step.successor
        return turn
    }
}
