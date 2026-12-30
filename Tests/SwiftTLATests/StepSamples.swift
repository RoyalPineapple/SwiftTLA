@testable import SwiftTLA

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

    func siteBindings(_ number: Int) throws -> [(action: Action, member: Self, requests: [TransitionEffectObservation])] {
        var result: [(action: Action, member: Self, requests: [TransitionEffectObservation])] = []
        try _visitSystemInside(number, for: nil, resuming: nil, services: nil, room: { true }) { event in
            if case .step(let move) = event {
                let step = try move.memberResult()
                result.append((move.action, step.member, step.requests))
            }
            return true
        }
        return result
    }
}

extension SystemSnapshot {
    func insideStep(_ number: Int) throws -> [Step] {
        var result: [Step] = []
        try _visitSystemInside(number, for: nil, resuming: nil, services: nil, room: { true }) { event in
            if case .step(let step) = event {
                result.append(.init(action: step.action, machine: step.successor, outputs: step.outputs, inside: number))
            }
            return true
        }
        return result
    }
}

extension SystemSnapshot {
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
