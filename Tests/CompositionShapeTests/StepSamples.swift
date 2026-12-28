@testable import SwiftTLA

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

    func siteBindings(_ number: Int) throws -> [(action: Action, member: Self, requests: [TransitionEffectObservation])] {
        var result: [(action: Action, member: Self, requests: [TransitionEffectObservation])] = []
        try _visitSystemInside(number, for: nil) { event in
            if case .step(let move) = event {
                let step = try move.memberResult()
                result.append((move.action, step.member, step.requests))
            }
            return true
        }
        return result
    }
}

extension SystemMachine {
    func offeredInputs() throws -> [Action] {
        var inputs: [Action] = []
        try Spec.visitInputs(at: snapshot.members, configuration: snapshot.configuration) { action, event in
            if case .step = event { inputs.append(action) }
        }
        return inputs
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
